"""Concurrent Multifolio checks against the disposable, networkless QA PostgreSQL container."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys
import time
from uuid import uuid4
import json


def local_sql(container, statement):
    result = subprocess.run(
        ["docker", "exec", "-i", container, "psql", "-XqAt", "-U", "postgres",
         "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-f", "-"],
        input=statement.encode(), capture_output=True, timeout=45,
    )
    if result.returncode:
        redacted = re.sub(rb"[a-f0-9-]{36}", b"[id]", result.stderr)
        raise RuntimeError(next((line.decode(errors="replace") for line in redacted.splitlines()
                                 if b"ERROR" in line), "local SQL failed"))
    return result.stdout.decode().strip().splitlines()


def fixture(container):
    path = Path(__file__).resolve().parents[3] / "supabase/tests/billing_link_issued_income.sql"
    source, sep, _ = path.read_text(encoding="utf-8").partition("-- MULTIFOLIO_FIXTURE_END")
    assert sep
    source = source.replace("multifolio-local", "multifolio-race-" + uuid4().hex)
    result = local_sql(container, source + """SELECT jsonb_build_object('tenant',pg_temp.id('t'),
        'company',pg_temp.id('a'),'actor',pg_temp.id('u'),'operator',pg_temp.id('operator'),
        'invoice',pg_temp.id('cfdi'),'ar',pg_temp.id('ar'),'a1',pg_temp.id('a1'),
        'a2',pg_temp.id('a2'),'xml',current_setting('d.xml')); COMMIT;""")
    return json.loads(result[-1])


def command(container, data, actor, expression, delay=0):
    claims = json.dumps({"sub": data[actor], "role": "authenticated",
                         "iss": "https://synthetic-access.invalid/auth/v1"})
    headers = json.dumps({"x-rotero-scope": "company", "x-rotero-company-id": data["company"]})
    delay_statement = f"SELECT pg_sleep({delay});" if delay else ""
    result = local_sql(container, f"""BEGIN; SET LOCAL ROLE authenticated;
      SET LOCAL request.jwt.claim.sub = '{data[actor]}';
      SET LOCAL request.jwt.claims = '{claims}'; SET LOCAL request.headers = '{headers}';
      {expr(data, expression)} {delay_statement} COMMIT;""")
    return json.loads(next(line for line in result if line.startswith("{")))


def expr(data, args):
    if args[0] == "link":
        invoice, xml = data["competing"] if len(args) > 3 else (data["invoice"], data["xml"])
        return (f"SELECT public.rpc_delivery_confirm_income_links('{data['tenant']}','{invoice}',"
                f"ARRAY['{data[args[1]]}'::uuid],'{xml}',{args[2]});")
    if args[0] == "correct":
        return (f"SELECT public.rpc_delivery_correct_income_link('{data['tenant']}','{data['invoice']}',"
                f"'{data['a1']}',ARRAY[]::uuid[],'synthetic race','{data['xml']}',{args[1]});")
    if args[0] == "close":
        return (f"SELECT public.rpc_delivery_operation_action('{data['tenant']}','{data['a1']}',"
                f"""'transition','{{"to_status":"closed"}}','{uuid4()}',0);""")
    if args[0] == "pay":
        return (f"SELECT public.rpc_delivery_record_receivable_payment('{data['tenant']}',"
                f"jsonb_build_object('invoice_id','{data['ar']}','amount',10,'currency','MXN','method','transfer'));")
    if args[0] == "pdf":
        return (f"SELECT public.rpc_delivery_download_income_annex('{data['tenant']}','{data['invoice']}');")
    raise ValueError(args[0])


def competing_invoice(container, data):
    path = Path(__file__).resolve().parents[3] / "supabase/tests/billing_link_issued_income.sql"
    sql = path.read_text(encoding="utf-8")
    # Reuse the synthetic substitute's verified document construction, but
    # give it its own receivable instead of reconciling the first one's.
    start, end = sql.index("DO $replacement$"), sql.index("END $replacement$;") + len("END $replacement$;")
    supplier = sql[start:end].replace(
        "UPDATE public.finance_invoices SET linked_cfdi_id=next_f,billing_document_id=doc WHERE id=pg_temp.id('ar');",
        """INSERT INTO public.finance_invoices(tenant_id,customer_id,direction,counterparty_name,reference,
              amount,currency,status,linked_cfdi_id,billing_document_id)
           VALUES(t,customer,'ar','Synthetic customer','RACE-COMPETING',116,'MXN','open',next_f,doc) RETURNING id INTO event;
           PERFORM pg_temp.resolve('finance_invoices',event,c);""",
    )
    prefix, _, _ = sql.partition("-- MULTIFOLIO_FIXTURE_END")
    helpers = prefix[prefix.index("CREATE FUNCTION pg_temp.resolve("):prefix.index("DO $fixtures$")]
    setting_reader = prefix[prefix.index("CREATE FUNCTION pg_temp.id("):prefix.index("CREATE FUNCTION pg_temp.link(")]
    setup = "\n".join(f"SET LOCAL d.{key} = '{data[field]}';" for key, field in (
        ("t", "tenant"), ("a", "company"), ("u", "actor"), ("cfdi", "invoice"), ("ar", "ar"),
    ))
    result = local_sql(container, f"""BEGIN;
        SET LOCAL ROLE rotero_finance_scope_owner;
        GRANT SELECT,INSERT ON private.finance_invoices_company_evidence,private.billing_documents_company_evidence TO postgres;
        RESET ROLE;
        {helpers} {setting_reader} {setup} {supplier}
        SELECT jsonb_build_array(current_setting('d.replacement'),current_setting('d.replacement_xml'));
        COMMIT;""")
    return tuple(json.loads(result[-1]))


def overlap(container, data, first, second):
    with ThreadPoolExecutor(max_workers=2) as executor:
        initiated = executor.submit(command, container, data, *first, 0.9)
        time.sleep(0.22)
        following = executor.submit(command, container, data, *second)
        return initiated.result(), following.result()


def main():
    container, = sys.argv[1:]
    inspected = subprocess.run(["docker", "inspect", "--type", "container", container],
                               capture_output=True, check=True, timeout=15)
    settings = json.loads(inspected.stdout)[0]
    assert settings["HostConfig"]["NetworkMode"] == "none"
    assert not settings["HostConfig"]["PortBindings"]
    assert settings["Config"]["Labels"].get("rotero.task") == "intmultifoliocert"

    data = fixture(container)
    first, duplicate = overlap(container, data, ("actor", ("link", "a1", 0)), ("actor", ("link", "a1", 0)))
    assert first["linked_count"] == 1 and duplicate["linked_count"] == 0
    stale = command(container, data, "actor", ("link", "a2", 0))
    assert stale == {"error": "stale_multifolio_revision"}
    pdf, repeated_pdf = overlap(container, data, ("actor", ("pdf",)), ("actor", ("pdf",)))
    assert pdf["revision"] == 1 and pdf == repeated_pdf
    closed, corrected = overlap(container, data, ("operator", ("close",)), ("actor", ("correct", 1)))
    assert closed["success"] and corrected["under_review"]
    assert local_sql(container, f"""SELECT count(*) FROM public.audit_log WHERE tenant_id='{data['tenant']}'
        AND action='operation_income_invoice_linked';""") == ["1"]

    data = fixture(container)
    assert command(container, data, "actor", ("link", "a1", 0))["linked_count"] == 1
    corrected, denied = overlap(container, data, ("actor", ("correct", 1)), ("operator", ("close",)))
    assert corrected["revision"] == 2 and denied == {"error": "billing_not_issued"}

    data = fixture(container)
    assert command(container, data, "actor", ("link", "a1", 0))["linked_count"] == 1
    paid, reviewed = overlap(container, data, ("actor", ("pay",)), ("actor", ("correct", 1)))
    assert paid["success"] and reviewed["under_review"]
    assert local_sql(container, f"SELECT sum(amount)=10 FROM public.finance_payments WHERE invoice_id='{data['ar']}';") == ["t"]

    data = fixture(container)
    data["competing"] = competing_invoice(container, data)
    accepted, conflict = overlap(container, data, ("actor", ("link", "a1", 0)),
                                 ("actor", ("link", "a1", 0, "competing")))
    assert accepted["linked_count"] == 1 and conflict == {"error": "billing_link_conflict"}

    print("MULTIFOLIO_CONCURRENCY=PASS retry, competing invoice, stale revision, PDF, close/correction, payment/correction")


if __name__ == "__main__":
    main()
