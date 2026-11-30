-- Internal invoice links and append-only annex revisions. Fiscal artifacts and receivables stay authoritative.
BEGIN;

SET LOCAL ROLE rotero_company_access_owner;
DO $cap$
DECLARE previous text;
BEGIN
 SELECT pg_catalog.pg_get_expr(conbin,conrelid) INTO STRICT previous
 FROM pg_catalog.pg_constraint
 WHERE conrelid='public.membership_company_capabilities'::regclass
   AND conname='membership_company_capabilities_capability_code_check';
 ALTER TABLE public.membership_company_capabilities DROP CONSTRAINT membership_company_capabilities_capability_code_check;
 EXECUTE format('ALTER TABLE public.membership_company_capabilities ADD CONSTRAINT membership_company_capabilities_capability_code_check CHECK ((%s) OR capability_code=''billing.multifolio.link'')',previous);
END $cap$;
SET LOCAL ROLE postgres;

DO $context$
DECLARE definition text; marker text:='''finance.write'',''pipeline.read''';
BEGIN
 SELECT pg_catalog.pg_get_functiondef('public.rpc_delivery_context(uuid)'::regprocedure) INTO STRICT definition;
 IF position(marker IN definition)=0 THEN RAISE EXCEPTION 'unreviewed company context'; END IF;
 EXECUTE replace(definition,marker,'''finance.write'',''billing.multifolio.link'',''pipeline.read''');
END $context$;

CREATE TABLE private.multifolio_revisions (
 cfdi_id uuid NOT NULL REFERENCES public.billing_cfdis(id),
 revision bigint NOT NULL,
 tenant_id uuid NOT NULL,
 company_id uuid NOT NULL,
 authored_by uuid NOT NULL,
 authored_at timestamptz NOT NULL DEFAULT now(),
 details jsonb NOT NULL,
 pdf bytea,
 PRIMARY KEY (cfdi_id, revision)
);
CREATE TABLE private.multifolio_accounting_reviews (
 cfdi_id uuid PRIMARY KEY REFERENCES public.billing_cfdis(id),
 tenant_id uuid NOT NULL,
 company_id uuid NOT NULL,
 receivable_id uuid REFERENCES public.finance_invoices(id),
 reason text NOT NULL,
 opened_at timestamptz NOT NULL DEFAULT now(),
 opened_by uuid,
 replacement_cfdi_id uuid REFERENCES public.billing_cfdis(id),
 resolved_by uuid,
 resolved_at timestamptz,
 resolution_note text,
 CHECK ((resolved_at IS NULL) = (resolved_by IS NULL))
);
CREATE TABLE private.multifolio_review_events (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 cfdi_id uuid NOT NULL REFERENCES private.multifolio_accounting_reviews(cfdi_id),
 event_type text NOT NULL CHECK (event_type IN ('opened','resolved')),
 actor_id uuid,
 reason text NOT NULL,
 occurred_at timestamptz NOT NULL DEFAULT now(),
 replacement_cfdi_id uuid REFERENCES public.billing_cfdis(id)
);
ALTER TABLE private.multifolio_revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.multifolio_accounting_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.multifolio_review_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.multifolio_revisions, private.multifolio_accounting_reviews, private.multifolio_review_events
 FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION private.multifolio_append_revision(p_tenant uuid,p_company uuid,p_cfdi uuid,p_actor uuid)
RETURNS bigint LANGUAGE plpgsql SET search_path='' AS $$
DECLARE next_revision bigint; snapshot jsonb;
BEGIN
 SELECT COALESCE(max(revision),0)+1 INTO next_revision FROM private.multifolio_revisions WHERE cfdi_id=p_cfdi;
 SELECT jsonb_build_object(
  'company',c.display_name,'customer',COALESCE(f.receptor_name,f.rfc_receptor),'serie',f.serie,
  'folio',f.folio,'uuid',f.uuid,'issued_at',f.fiscal_stamped_at,
  'folios',COALESCE((SELECT jsonb_agg(o.reference_code ORDER BY o.reference_code,o.id)
    FROM public.operation_billing b JOIN public.operations o ON (o.id,o.tenant_id)=(b.operation_id,b.tenant_id)
    WHERE b.tenant_id=p_tenant AND b.linked_cfdi_id=f.id AND b.status='issued' AND o.company_id=p_company
      AND o.company_classification_status='resolved'),'[]'::jsonb))
 INTO STRICT snapshot
 FROM public.billing_cfdis f JOIN public.companies c ON (c.id,c.tenant_id)=(f.company_id,f.tenant_id)
 WHERE f.id=p_cfdi AND f.tenant_id=p_tenant AND f.company_id=p_company;
 INSERT INTO private.multifolio_revisions(cfdi_id,revision,tenant_id,company_id,authored_by,details)
 VALUES (p_cfdi,next_revision,p_tenant,p_company,p_actor,snapshot);
 RETURN next_revision;
END $$;

CREATE FUNCTION private.multifolio_open_review(p_tenant uuid,p_company uuid,p_cfdi uuid,p_reason text,p_actor uuid)
RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 INSERT INTO private.multifolio_accounting_reviews(cfdi_id,tenant_id,company_id,receivable_id,reason,opened_by)
 SELECT p_cfdi,p_tenant,p_company,
  (SELECT CASE WHEN count(*)=1 THEN (array_agg(i.id))[1] END FROM public.finance_invoices i
   WHERE i.tenant_id=p_tenant AND i.company_id=p_company AND i.direction='ar'
    AND (i.linked_cfdi_id=p_cfdi OR EXISTS(SELECT FROM public.billing_documents d
         WHERE d.id=i.billing_document_id AND d.tenant_id=p_tenant AND d.company_id=p_company AND d.linked_cfdi_id=p_cfdi))),
  p_reason,p_actor
 ON CONFLICT(cfdi_id) DO UPDATE SET reason=EXCLUDED.reason, opened_at=now(), opened_by=EXCLUDED.opened_by,
   resolved_at=NULL,resolved_by=NULL,resolution_note=NULL
 WHERE private.multifolio_accounting_reviews.resolved_at IS NOT NULL;
 IF FOUND THEN
  INSERT INTO private.multifolio_review_events(cfdi_id,event_type,actor_id,reason)
  VALUES (p_cfdi,'opened',p_actor,p_reason);
 END IF;
END $$;

CREATE FUNCTION private.multifolio_capture_cancellation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NEW.company_id IS NOT NULL
  AND (NEW.status='cancelado' OR NEW.fiscal_status='cancelled' OR NEW.cancelled_at IS NOT NULL OR NEW.fiscal_cancelled_at IS NOT NULL)
  AND NOT (OLD.status='cancelado' OR OLD.fiscal_status='cancelled' OR OLD.cancelled_at IS NOT NULL OR OLD.fiscal_cancelled_at IS NOT NULL)
  AND EXISTS(SELECT FROM public.operation_billing b WHERE b.tenant_id=NEW.tenant_id AND b.linked_cfdi_id=NEW.id AND b.status='issued')
 THEN
  PERFORM private.multifolio_open_review(NEW.tenant_id,NEW.company_id,NEW.id,'cfdi_cancelled',auth.uid());
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER multifolio_capture_cancellation AFTER UPDATE OF status,fiscal_status,cancelled_at,fiscal_cancelled_at
 ON public.billing_cfdis FOR EACH ROW EXECUTE FUNCTION private.multifolio_capture_cancellation();

CREATE FUNCTION private.multifolio_cfdi_blocked(p_tenant uuid,p_cfdi uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT EXISTS(SELECT FROM public.billing_cfdis f WHERE f.tenant_id=p_tenant AND f.id=p_cfdi
  AND (f.status='cancelado' OR f.fiscal_status='cancelled' OR f.cancelled_at IS NOT NULL OR f.fiscal_cancelled_at IS NOT NULL))
 OR EXISTS(SELECT FROM private.multifolio_accounting_reviews r WHERE r.tenant_id=p_tenant AND r.cfdi_id=p_cfdi AND r.resolved_at IS NULL)
$$;

CREATE FUNCTION private.multifolio_receivable_blocked(p_tenant uuid,p_invoice uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT EXISTS(SELECT FROM private.multifolio_accounting_reviews r
   JOIN public.finance_invoices i ON (i.id,i.tenant_id,i.company_id)=(p_invoice,r.tenant_id,r.company_id)
   LEFT JOIN public.billing_documents d ON (d.id,d.tenant_id,d.company_id)=(i.billing_document_id,i.tenant_id,i.company_id)
   WHERE r.tenant_id=p_tenant AND r.resolved_at IS NULL
    AND (r.receivable_id=i.id OR r.cfdi_id=i.linked_cfdi_id OR r.cfdi_id=d.linked_cfdi_id))
 OR EXISTS(SELECT FROM public.finance_invoices i
   LEFT JOIN public.billing_documents d ON (d.id,d.tenant_id,d.company_id)=(i.billing_document_id,i.tenant_id,i.company_id)
   WHERE i.id=p_invoice AND i.tenant_id=p_tenant
    AND (private.multifolio_cfdi_blocked(p_tenant,i.linked_cfdi_id)
       OR private.multifolio_cfdi_blocked(p_tenant,d.linked_cfdi_id)));
$$;

REVOKE ALL ON FUNCTION private.multifolio_append_revision(uuid,uuid,uuid,uuid),
 private.multifolio_open_review(uuid,uuid,uuid,text,uuid),private.multifolio_capture_cancellation(),
 private.multifolio_cfdi_blocked(uuid,uuid),private.multifolio_receivable_blocked(uuid,uuid)
FROM PUBLIC,anon,authenticated,service_role;



CREATE FUNCTION private.delivery_multifolio_links(
    p_tenant_id uuid, p_cfdi_id uuid, p_operation_ids uuid[], p_requested_folios text[],
    p_xml_base64 text, p_apply boolean, p_expected_revision bigint, p_original_uuid uuid DEFAULT NULL,
    p_remove_operation_id uuid DEFAULT NULL, p_reason text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SET search_path = '' AS $body$
DECLARE
    company uuid;
    actor uuid;
    cfdi public.billing_cfdis%ROWTYPE;
    file public.document_files%ROWTYPE;
    billing_document public.billing_documents%ROWTYPE;
    receivable public.finance_invoices%ROWTYPE;
    op record;
    canonical_document_id uuid;
    receivable_id uuid;
    canonical_customer_id uuid;
    operation_count integer := 0;
    pending_links integer := 0;
    linked_count integer := 0;
    linked_operation uuid;
    xml_bytes bytea;
    xml_text text;
    invoice_xml xml;
    invoice record;
    revision bigint;
    reason text;
    outcome text;
    removed_status text;
    results jsonb := '[]';
BEGIN
    actor := auth.uid();
    IF actor IS NULL OR NOT COALESCE(private.delivery_required(p_tenant_id), false)
       OR NOT public.tanda1_user_has_role(p_tenant_id, ARRAY['admin', 'finance'])
       OR NOT COALESCE(private.delivery_finance_write_target(p_tenant_id, 'cfdi', NULL), false)
       OR NOT private.delivery_cap(p_tenant_id,'billing.multifolio.link')
    THEN RETURN jsonb_build_object('error', 'unauthorized'); END IF;
    company := (private.delivery_company_ids())[1];

    IF p_cfdi_id IS NULL
       OR (p_apply AND (p_operation_ids IS NULL OR cardinality(p_operation_ids) > 100
           OR (cardinality(p_operation_ids)=0 AND p_remove_operation_id IS NULL)
           OR (cardinality(p_operation_ids)>0 AND array_ndims(p_operation_ids) IS DISTINCT FROM 1)
           OR cardinality(p_operation_ids) <> (SELECT count(DISTINCT id) FROM unnest(p_operation_ids) AS ids(id))))
       OR (p_remove_operation_id IS NOT NULL AND (NOT p_apply OR p_remove_operation_id=ANY(p_operation_ids)
           OR NULLIF(btrim(p_reason),'') IS NULL OR char_length(p_reason)>500))
       OR (p_requested_folios IS NOT NULL AND (
           cardinality(p_requested_folios) NOT BETWEEN 1 AND 100
           OR array_ndims(p_requested_folios) IS DISTINCT FROM 1
           OR cardinality(p_requested_folios) <> (SELECT count(DISTINCT folio) FROM unnest(p_requested_folios) AS items(folio))
           OR EXISTS(SELECT FROM unnest(p_requested_folios) AS items(folio) WHERE octet_length(folio) NOT BETWEEN 1 AND 1024)))
       OR ((p_apply OR p_requested_folios IS NOT NULL)
           AND (p_xml_base64 IS NULL OR octet_length(p_xml_base64) NOT BETWEEN 1 AND 2666668))
    THEN RETURN jsonb_build_object('error', 'invalid_payload'); END IF;

    IF p_apply THEN
        -- Serialize with existing company classification and Finance writes in this tenant.
        PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_tenant_id::text, 7007));
    END IF;
    IF company IS NULL OR NOT COALESCE(private.delivery_finance_write_target(p_tenant_id, 'cfdi', p_cfdi_id), false)
    THEN RETURN jsonb_build_object('error', 'unauthorized'); END IF;
    -- Keep the same issued state and artifact binding throughout the link.
    SELECT * INTO cfdi FROM public.billing_cfdis
    WHERE id = p_cfdi_id AND tenant_id = p_tenant_id AND company_id = company
      AND company_classification_status = 'resolved'
    FOR SHARE;
    IF NOT FOUND THEN RETURN jsonb_build_object('error', 'unauthorized'); END IF;
    IF NOT EXISTS (SELECT FROM public.companies c WHERE c.id=company AND c.tenant_id=p_tenant_id
     AND c.status='active' AND c.rfc_normalized=upper(btrim(cfdi.rfc_emisor)))
    THEN RETURN jsonb_build_object('error','invoice_issuer_mismatch'); END IF;
    IF private.multifolio_cfdi_blocked(p_tenant_id,p_cfdi_id)
    THEN RETURN jsonb_build_object('error','multifolio_under_review'); END IF;
    IF cfdi.fiscal_status <> 'stamped' OR cfdi.status = 'cancelado'
       OR cfdi.cancelled_at IS NOT NULL OR cfdi.fiscal_cancelled_at IS NOT NULL
       OR cfdi.fiscal_stamped_at IS NULL OR cfdi.fiscal_environment = 'sandbox'
       OR cfdi.uuid IS NULL OR cfdi.uuid !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    THEN RETURN jsonb_build_object('error', 'invoice_not_issued'); END IF;

    SELECT * INTO file FROM public.document_files
    WHERE id = cfdi.xml_document_file_id AND tenant_id = p_tenant_id AND company_id = company
      AND status = 'active' AND storage_bucket = 'tenant-documents' AND file_kind = 'fiscal_xml'
      AND source_module = 'billing' AND source_entity_type = 'billing_cfdi' AND source_entity_id = cfdi.id
    FOR SHARE;
    IF NOT FOUND OR file.checksum_sha256 IS NULL
    THEN RETURN jsonb_build_object('error', 'verified_xml_required'); END IF;

    FOR billing_document IN
        SELECT * FROM public.billing_documents
        WHERE tenant_id = p_tenant_id AND linked_cfdi_id = cfdi.id AND status NOT IN ('cancelled', 'voided')
        ORDER BY id FOR SHARE
    LOOP
        IF canonical_document_id IS NOT NULL OR billing_document.company_id IS DISTINCT FROM company
           OR billing_document.company_classification_status <> 'resolved'
           OR billing_document.document_direction <> 'ingreso' OR billing_document.document_type <> 'cfdi_ingreso'
        THEN RETURN jsonb_build_object('error', 'income_document_required'); END IF;
        canonical_document_id := billing_document.id;
        canonical_customer_id := billing_document.customer_id;
    END LOOP;
    IF canonical_document_id IS NULL THEN RETURN jsonb_build_object('error', 'income_document_required'); END IF;

    FOR receivable IN
        SELECT * FROM public.finance_invoices
        WHERE tenant_id = p_tenant_id AND direction = 'ar' AND status <> 'void'
          AND (linked_cfdi_id = cfdi.id OR finance_invoices.billing_document_id = canonical_document_id)
        ORDER BY id FOR UPDATE
    LOOP
        IF receivable_id IS NOT NULL OR receivable.company_id IS DISTINCT FROM company
           OR receivable.company_classification_status <> 'resolved' OR receivable.status = 'draft'
           OR receivable.customer_id IS DISTINCT FROM canonical_customer_id
           OR receivable.currency <> cfdi.currency OR receivable.amount IS DISTINCT FROM cfdi.total
           OR (receivable.linked_cfdi_id IS NOT NULL AND receivable.linked_cfdi_id <> cfdi.id)
           OR (receivable.billing_document_id IS NOT NULL AND receivable.billing_document_id <> canonical_document_id)
        THEN RETURN jsonb_build_object('error', 'single_receivable_required'); END IF;
        receivable_id := receivable.id;
    END LOOP;
    IF receivable_id IS NULL THEN RETURN jsonb_build_object('error', 'single_receivable_required'); END IF;

    IF canonical_customer_id IS NULL OR NOT EXISTS(
        SELECT FROM public.customers c WHERE c.id=canonical_customer_id AND c.tenant_id=p_tenant_id
          AND upper(btrim(c.tax_id))=upper(btrim(cfdi.rfc_receptor))
    ) THEN RETURN jsonb_build_object('error','invoice_customer_mismatch'); END IF;
    SELECT COALESCE(max(r.revision),0) INTO revision FROM private.multifolio_revisions r WHERE r.cfdi_id=p_cfdi_id;
    IF NOT p_apply AND p_requested_folios IS NULL AND p_original_uuid IS NULL THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object('folio',o.reference_code,'operation_id',o.id)
             ORDER BY o.reference_code), '[]'::jsonb) INTO results
        FROM public.operation_billing b
        JOIN public.operations o ON o.id = b.operation_id AND o.tenant_id = b.tenant_id
        WHERE b.tenant_id = p_tenant_id AND b.linked_cfdi_id = cfdi.id AND b.status = 'issued'
          AND o.company_id = company AND o.company_classification_status = 'resolved';
        RETURN jsonb_build_object('xml_file_id', file.id, 'links', results, 'revision',revision);
    END IF;

    BEGIN
        xml_bytes := decode(p_xml_base64, 'base64');
        IF octet_length(xml_bytes) > 2000000 OR octet_length(xml_bytes) <> file.size_bytes
           OR encode(pg_catalog.sha256(xml_bytes), 'hex') <> file.checksum_sha256
        THEN RETURN jsonb_build_object('error', 'xml_integrity_mismatch'); END IF;
        xml_text := convert_from(xml_bytes, 'UTF8');
        IF xml_text ~* '<!DOCTYPE|<!ENTITY'
        THEN RETURN jsonb_build_object('error', 'invalid_xml'); END IF;
        invoice_xml := XMLPARSE(DOCUMENT xml_text);
        SELECT * INTO invoice
        FROM XMLTABLE(
            XMLNAMESPACES ('http://www.sat.gob.mx/cfd/4' AS cfdi,
                           'http://www.sat.gob.mx/TimbreFiscalDigital' AS tfd),
            '/cfdi:Comprobante' PASSING invoice_xml
            COLUMNS version text PATH '@Version', kind text PATH '@TipoDeComprobante',
                currency text PATH '@Moneda', total numeric PATH '@Total',
                issuer text PATH 'cfdi:Emisor/@Rfc', receiver text PATH 'cfdi:Receptor/@Rfc',
                uuid text PATH 'cfdi:Complemento/tfd:TimbreFiscalDigital/@UUID'
        );
        IF NOT FOUND OR invoice.version IS DISTINCT FROM '4.0' OR invoice.kind IS DISTINCT FROM 'I'
           OR lower(invoice.uuid) IS DISTINCT FROM lower(cfdi.uuid)
           OR invoice.issuer IS DISTINCT FROM cfdi.rfc_emisor OR invoice.receiver IS DISTINCT FROM cfdi.rfc_receptor
           OR invoice.currency IS DISTINCT FROM cfdi.currency OR invoice.total IS DISTINCT FROM cfdi.total
        THEN RETURN jsonb_build_object('error', 'income_xml_mismatch'); END IF;
        IF p_original_uuid IS NOT NULL AND NOT EXISTS (
            SELECT FROM XMLTABLE(
                XMLNAMESPACES ('http://www.sat.gob.mx/cfd/4' AS cfdi),
                '/cfdi:Comprobante/cfdi:CfdiRelacionados[@TipoRelacion="04"]/cfdi:CfdiRelacionado'
                PASSING invoice_xml COLUMNS related text PATH '@UUID'
            ) AS related WHERE lower(related.related)=p_original_uuid::text
        ) THEN RETURN jsonb_build_object('error','replacement_not_verified'); END IF;
    EXCEPTION WHEN data_exception THEN
        RETURN jsonb_build_object('error', 'invalid_xml');
    END;

    IF p_original_uuid IS NOT NULL THEN
        RETURN jsonb_build_object('customer_id',canonical_customer_id,'receivable_id',receivable_id);
    END IF;

    IF p_apply THEN
        -- Lock only scoped operations in a common order. Review never changes Billing.
        PERFORM id FROM public.operations
        WHERE tenant_id = p_tenant_id AND company_id = company AND company_classification_status = 'resolved'
          AND id = ANY(p_operation_ids)
        ORDER BY id FOR UPDATE;
        GET DIAGNOSTICS operation_count = ROW_COUNT;
        IF operation_count <> cardinality(p_operation_ids)
        THEN RETURN jsonb_build_object('error', 'unauthorized'); END IF;

        PERFORM operation_id FROM public.operation_billing
        WHERE operation_id = ANY(p_operation_ids)
        ORDER BY operation_id FOR UPDATE;
    END IF;

    FOR op IN
        WITH requested AS (
            SELECT id, NULL::text AS folio, priority
            FROM unnest(p_operation_ids) WITH ORDINALITY AS ids(id, priority)
            UNION ALL
            SELECT NULL::uuid, folio, priority
            FROM unnest(p_requested_folios) WITH ORDINALITY AS items(folio, priority)
        )
        SELECT o.id, COALESCE(o.reference_code, r.folio) AS folio, o.status, o.customer_id,
            b.id AS billing_id, b.tenant_id AS billing_tenant, b.status AS billing_status, b.linked_cfdi_id
        FROM requested r
        LEFT JOIN public.operations o
          ON o.tenant_id = p_tenant_id AND o.company_id = company AND o.company_classification_status = 'resolved'
         AND (o.id = r.id OR o.reference_code = r.folio)
        LEFT JOIN public.operation_billing b ON b.operation_id = o.id
        ORDER BY r.priority
    LOOP
        reason := NULL;
        outcome := 'ready';
        IF op.id IS NULL THEN
            reason := 'folio_not_available';
        ELSIF op.customer_id IS DISTINCT FROM canonical_customer_id THEN
            reason := 'operation_customer_mismatch';
        ELSIF op.billing_status = 'issued' AND op.billing_tenant = p_tenant_id AND op.linked_cfdi_id = cfdi.id
              AND op.status IN ('delivered', 'closed') THEN
            outcome := 'already_linked';
        ELSIF op.status <> 'delivered' THEN
            reason := 'operation_not_delivered';
        ELSIF op.billing_id IS NOT NULL AND (
            op.billing_tenant <> p_tenant_id OR op.billing_status <> 'draft'
            OR (op.linked_cfdi_id IS NOT NULL AND op.linked_cfdi_id <> cfdi.id)
        ) THEN
            reason := 'billing_link_conflict';
        END IF;

        IF p_apply THEN
            IF reason IS NOT NULL THEN RETURN jsonb_build_object('error', reason); END IF;
            IF outcome = 'ready' THEN pending_links := pending_links + 1; END IF;
        ELSE
            results := results || jsonb_build_array(jsonb_build_object('folio', op.folio,
                'operation_id', CASE WHEN reason IS NULL THEN op.id END,
                'status', CASE WHEN reason IS NULL THEN outcome ELSE 'rejected' END, 'reason', reason));
        END IF;
    END LOOP;
    IF NOT p_apply THEN RETURN jsonb_build_object('results', results,'revision',revision); END IF;
    IF pending_links=0 AND p_remove_operation_id IS NULL
    THEN RETURN jsonb_build_object('success',true,'linked_count',0,'revision',revision); END IF;
    IF p_expected_revision IS DISTINCT FROM revision
    THEN RETURN jsonb_build_object('error','stale_multifolio_revision'); END IF;
    IF p_remove_operation_id IS NOT NULL THEN
        SELECT o.status INTO removed_status FROM public.operations o JOIN public.operation_billing b
          ON (b.operation_id,b.tenant_id)=(o.id,o.tenant_id)
        WHERE o.id=p_remove_operation_id AND o.tenant_id=p_tenant_id AND o.company_id=company
          AND o.customer_id=canonical_customer_id AND o.company_classification_status='resolved'
          AND b.status='issued' AND b.linked_cfdi_id=p_cfdi_id FOR UPDATE OF o,b;
        IF NOT FOUND THEN RETURN jsonb_build_object('error','billing_link_conflict'); END IF;
        IF removed_status='closed' OR receivable.status='paid' OR EXISTS(SELECT FROM public.finance_payments WHERE invoice_id=receivable_id)
          OR EXISTS(SELECT FROM public.billing_payment_complements WHERE finance_invoice_id=receivable_id) THEN
            PERFORM private.multifolio_open_review(p_tenant_id,company,p_cfdi_id,btrim(p_reason),actor);
            RETURN jsonb_build_object('success',true,'under_review',true,'linked_count',0,'revision',revision);
        END IF;
        IF removed_status<>'delivered' THEN RETURN jsonb_build_object('error','operation_not_delivered'); END IF;
        IF revision=0 THEN PERFORM private.multifolio_append_revision(p_tenant_id,company,p_cfdi_id,actor); END IF;
        UPDATE public.operation_billing SET status='draft',linked_cfdi_id=NULL,billing_reference=NULL,
          issued_at=NULL,issued_by=NULL,updated_at=now()
        WHERE operation_id=p_remove_operation_id AND tenant_id=p_tenant_id;
        PERFORM public.rpc_write_audit(p_tenant_id,'operation_income_invoice_unlinked','operation',
            p_remove_operation_id,jsonb_build_object('cfdi_id',p_cfdi_id,'reason',btrim(p_reason),'replacement_operation_ids',p_operation_ids));
    END IF;

    FOR linked_operation IN
        INSERT INTO public.operation_billing AS existing (
            tenant_id, operation_id, status, linked_cfdi_id, billing_reference, issued_at, issued_by
        )
        SELECT p_tenant_id, ids.id, 'issued', cfdi.id, cfdi.uuid, cfdi.fiscal_stamped_at, actor
        FROM unnest(p_operation_ids) AS ids(id) ORDER BY ids.id
        ON CONFLICT (operation_id) DO UPDATE
          SET status = EXCLUDED.status, linked_cfdi_id = EXCLUDED.linked_cfdi_id,
              billing_reference = EXCLUDED.billing_reference, issued_at = EXCLUDED.issued_at, issued_by = EXCLUDED.issued_by
        WHERE existing.tenant_id = p_tenant_id AND existing.status = 'draft'
          AND (existing.linked_cfdi_id IS NULL OR existing.linked_cfdi_id = cfdi.id)
        RETURNING operation_id
    LOOP
        PERFORM public.rpc_write_audit(p_tenant_id, 'operation_income_invoice_linked', 'operation',
            linked_operation, jsonb_build_object('cfdi_id', cfdi.id, 'finance_invoice_id', receivable_id));
        linked_count := linked_count + 1;
    END LOOP;
    IF linked_count <> pending_links THEN
        RAISE EXCEPTION USING ERRCODE = '40001', MESSAGE = 'operation_billing_changed';
    END IF;
    revision:=private.multifolio_append_revision(p_tenant_id,company,p_cfdi_id,actor);
    RETURN jsonb_build_object('success', true, 'linked_count', linked_count,'revision',revision);
END $body$;

REVOKE ALL ON FUNCTION private.delivery_multifolio_links(uuid,uuid,uuid[],text[],text,boolean,bigint,uuid,uuid,text)
FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.rpc_delivery_review_issued_income(
 p_tenant_id uuid,p_cfdi_id uuid,p_folios text[] DEFAULT NULL,p_xml_base64 text DEFAULT NULL
) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT private.delivery_multifolio_links(p_tenant_id,p_cfdi_id,NULL,p_folios,p_xml_base64,false,NULL)
$$;

-- The old writer cannot bypass revision checks or the new explicit grant.
REVOKE ALL ON FUNCTION public.rpc_delivery_link_issued_income(uuid,uuid,uuid[],text)
 FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.rpc_delivery_confirm_income_links(p_tenant_id uuid,p_cfdi_id uuid,
 p_operation_ids uuid[],p_xml_base64 text,p_expected_revision bigint)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT private.delivery_multifolio_links(p_tenant_id,p_cfdi_id,p_operation_ids,NULL,p_xml_base64,true,p_expected_revision)
$$;

CREATE FUNCTION public.rpc_delivery_correct_income_link(p_tenant_id uuid,p_cfdi_id uuid,
 p_operation_id uuid,p_replace_operation_ids uuid[],p_reason text,p_xml_base64 text,p_expected_revision bigint)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT CASE WHEN p_operation_id IS NULL OR cardinality(p_replace_operation_ids)>1
  THEN jsonb_build_object('error','invalid_payload')
  ELSE private.delivery_multifolio_links(p_tenant_id,p_cfdi_id,p_replace_operation_ids,NULL,p_xml_base64,true,
    p_expected_revision,NULL,p_operation_id,p_reason) END
$$;

CREATE FUNCTION public.rpc_delivery_income_accounting_review(p_tenant_id uuid,p_cfdi_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE result jsonb; versions jsonb; writer boolean;
BEGIN
 writer:=private.delivery_cap(p_tenant_id,'billing.multifolio.link')
  AND private.delivery_finance_write_target(p_tenant_id,'cfdi',p_cfdi_id);
 IF NOT private.delivery_required(p_tenant_id) OR p_cfdi_id IS NULL
  OR NOT (writer OR (private.delivery_cap(p_tenant_id,'billing.document.read')
    AND private.delivery_cap(p_tenant_id,'financial.full.read')
    AND cardinality(private.delivery_company_ids())=1
    AND COALESCE(private.delivery_root_company(p_tenant_id,'billing_cfdi',p_cfdi_id)=(private.delivery_company_ids())[1],false)
    AND NOT private.fiscal02_is_lab_entity('cfdi',p_cfdi_id)))
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 IF writer THEN
  SELECT jsonb_build_object('pending',r.resolved_at IS NULL,'reason',r.reason,
    'replacement_cfdi_id',r.replacement_cfdi_id,'opened_at',r.opened_at,'resolved_at',r.resolved_at)
  INTO result FROM private.multifolio_accounting_reviews r
  WHERE r.tenant_id=p_tenant_id AND r.cfdi_id=p_cfdi_id;
 END IF;
 SELECT COALESCE(jsonb_agg(r.revision ORDER BY r.revision DESC),'[]'::jsonb) INTO versions
 FROM private.multifolio_revisions r WHERE r.tenant_id=p_tenant_id AND r.cfdi_id=p_cfdi_id;
 RETURN COALESCE(result,jsonb_build_object('pending',false))||jsonb_build_object('annex_revisions',versions);
END $$;

CREATE FUNCTION public.rpc_delivery_find_income_replacement(p_tenant_id uuid,p_cfdi_id uuid,p_fiscal_uuid uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE replacement uuid; result jsonb;
BEGIN
 IF NOT private.delivery_required(p_tenant_id) OR NOT private.delivery_cap(p_tenant_id,'billing.multifolio.link')
  OR NOT private.delivery_finance_write_target(p_tenant_id,'cfdi',p_cfdi_id)
  OR p_cfdi_id IS NULL THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 SELECT n.id INTO replacement FROM public.billing_cfdis p JOIN public.billing_cfdis n
  ON (n.tenant_id,n.company_id,n.rfc_emisor,n.rfc_receptor)=(p.tenant_id,p.company_id,p.rfc_emisor,p.rfc_receptor)
 WHERE p.id=p_cfdi_id AND p.tenant_id=p_tenant_id AND p.company_id=(private.delivery_company_ids())[1]
  AND n.id<>p.id AND lower(n.uuid)=p_fiscal_uuid::text;
 IF replacement IS NULL THEN RETURN jsonb_build_object('error','replacement_not_verified'); END IF;
 result:=private.delivery_multifolio_links(p_tenant_id,replacement,NULL,NULL,NULL,false,NULL);
 IF result ? 'error' THEN RETURN result; END IF;
 RETURN jsonb_build_object('id',replacement,'xml_file_id',result->'xml_file_id');
END $$;

CREATE FUNCTION public.rpc_delivery_resolve_income_review(p_tenant_id uuid,p_cfdi_id uuid,
 p_replacement_cfdi_id uuid,p_xml_base64 text,p_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE prior public.billing_cfdis%ROWTYPE; successor public.billing_cfdis%ROWTYPE;
 review private.multifolio_accounting_reviews%ROWTYPE; validated jsonb; owner_customer uuid;
BEGIN
 IF p_cfdi_id IS NULL OR NOT private.delivery_required(p_tenant_id)
  OR NOT private.delivery_cap(p_tenant_id,'billing.multifolio.link')
  OR NOT private.delivery_finance_write_target(p_tenant_id,'cfdi',p_cfdi_id)
  OR NOT public.tanda1_user_has_role(p_tenant_id,ARRAY['admin','finance'])
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 IF NULLIF(btrim(p_note),'') IS NULL OR char_length(p_note)>500
  OR p_replacement_cfdi_id=p_cfdi_id THEN RETURN jsonb_build_object('error','invalid_payload'); END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_tenant_id::text,7007));
 SELECT * INTO prior FROM public.billing_cfdis WHERE id=p_cfdi_id AND tenant_id=p_tenant_id
  AND company_id=(private.delivery_company_ids())[1] FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 SELECT * INTO review FROM private.multifolio_accounting_reviews
  WHERE cfdi_id=p_cfdi_id AND tenant_id=p_tenant_id AND company_id=prior.company_id FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('error','review_not_found'); END IF;
 IF review.resolved_at IS NOT NULL THEN
  IF review.replacement_cfdi_id IS NOT DISTINCT FROM p_replacement_cfdi_id AND review.resolution_note=btrim(p_note)
  THEN RETURN jsonb_build_object('success',true); END IF;
  RETURN jsonb_build_object('error','stale_multifolio_revision');
 END IF;
 IF p_replacement_cfdi_id IS NOT NULL THEN
  IF NULLIF(prior.uuid,'') IS NULL OR p_xml_base64 IS NULL OR octet_length(p_xml_base64) NOT BETWEEN 1 AND 2666668
  THEN RETURN jsonb_build_object('error','replacement_not_verified'); END IF;
  SELECT * INTO successor FROM public.billing_cfdis WHERE id=p_replacement_cfdi_id AND tenant_id=p_tenant_id
   AND company_id=prior.company_id AND rfc_emisor=prior.rfc_emisor AND rfc_receptor=prior.rfc_receptor FOR SHARE;
  IF NOT FOUND THEN RETURN jsonb_build_object('error','replacement_not_verified'); END IF;
  validated:=private.delivery_multifolio_links(p_tenant_id,p_replacement_cfdi_id,NULL,NULL,p_xml_base64,false,NULL,prior.uuid::uuid);
  IF validated ? 'error' THEN RETURN validated; END IF;
  SELECT customer_id INTO owner_customer FROM public.finance_invoices
  WHERE id=review.receivable_id AND tenant_id=p_tenant_id AND company_id=prior.company_id FOR SHARE;
  IF owner_customer IS NULL OR owner_customer IS DISTINCT FROM (validated->>'customer_id')::uuid
    OR review.receivable_id IS DISTINCT FROM (validated->>'receivable_id')::uuid
  THEN RETURN jsonb_build_object('error','replacement_receivable_unreconciled'); END IF;
 END IF;
 UPDATE private.multifolio_accounting_reviews SET replacement_cfdi_id=p_replacement_cfdi_id,
  resolved_at=now(),resolved_by=auth.uid(),resolution_note=btrim(p_note) WHERE cfdi_id=p_cfdi_id;
 INSERT INTO private.multifolio_review_events(cfdi_id,event_type,actor_id,reason,replacement_cfdi_id)
 VALUES (p_cfdi_id,'resolved',auth.uid(),btrim(p_note),p_replacement_cfdi_id);
 PERFORM public.rpc_write_audit(p_tenant_id,'multifolio_accounting_review_resolved','billing_cfdi',
  p_cfdi_id,jsonb_build_object('replacement_cfdi_id',p_replacement_cfdi_id,'note',btrim(p_note)));
 RETURN jsonb_build_object('success',true);
END $$;

-- Keep one immutable PDF per revision. WinAnsi covers the Spanish alphabet;
-- unsupported glyphs fail visibly without discarding the underlying snapshot.
CREATE FUNCTION private.multifolio_render_pdf(p_details jsonb,p_revision bigint)
RETURNS bytea LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
DECLARE lines text[]; folios text[]; pages int; page int; row_number int; n int; obj int;
 bare text:='%PDF-1.4'||chr(10); content text; objects text[]; offsets int[]; xref int; kids text;
BEGIN
 SELECT array_agg(v ORDER BY ord) INTO folios
  FROM jsonb_array_elements_text(p_details->'folios') WITH ORDINALITY AS f(v,ord);
 lines:=ARRAY['Anexo interno de folios','Empresa: '||COALESCE(p_details->>'company',''),
  'Cliente: '||COALESCE(p_details->>'customer',''),
  'Factura (serie y folio): '||concat_ws(' ',p_details->>'serie',p_details->>'folio'),
  'UUID: '||COALESCE(p_details->>'uuid',''),
  'Fecha de emisión: '||COALESCE(p_details->>'issued_at',''),
  'Revisión: '||p_revision::text,'','Folios internos de operación'];
 FOREACH content IN ARRAY COALESCE(folios,ARRAY[]::text[]) LOOP
  SELECT lines||array_agg(substring(content FROM pos FOR 80) ORDER BY pos) INTO lines
  FROM generate_series(1,greatest(char_length(content),1),80) AS p(pos);
 END LOOP;
 pages:=greatest(1,(cardinality(lines)+38)/39);
 SELECT string_agg((4+(i-1)*2)::text||' 0 R',' ' ORDER BY i) INTO kids FROM generate_series(1,pages) AS s(i);
 objects:=ARRAY['<< /Type /Catalog /Pages 2 0 R >>',
  format('<< /Type /Pages /Kids [%s] /Count %s >>',kids,pages),
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>'];
 FOR page IN 1..pages LOOP
  content:='BT /F1 11 Tf 48 795 Td 18 TL'||chr(10);
  FOR row_number IN ((page-1)*39+1)..least(page*39,cardinality(lines)) LOOP
   content:=content||'<'||encode(convert_to(regexp_replace(lines[row_number],'[[:cntrl:]]',' ','g'),'WIN1252'),'hex')||'> Tj T*'||chr(10);
  END LOOP;
  content:=content||'ET'||chr(10);
  objects:=objects||ARRAY[format('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents %s 0 R >>',5+(page-1)*2),
    '<< /Length '||octet_length(content)||' >>'||chr(10)||'stream'||chr(10)||content||'endstream'];
 END LOOP;
 n:=cardinality(objects);
 FOR obj IN 1..n LOOP
  offsets:=array_append(offsets,octet_length(bare));
  bare:=bare||obj||' 0 obj'||chr(10)||objects[obj]||chr(10)||'endobj'||chr(10);
 END LOOP;
 xref:=octet_length(bare);
 bare:=bare||'xref'||chr(10)||'0 '||(n+1)||chr(10)||'0000000000 65535 f '||chr(10);
 FOREACH obj IN ARRAY offsets LOOP
  bare:=bare||lpad(obj::text,10,'0')||' 00000 n '||chr(10);
 END LOOP;
 RETURN convert_to(bare||'trailer'||chr(10)||format('<< /Size %s /Root 1 0 R >>',n+1)||chr(10)||
  'startxref'||chr(10)||xref||chr(10)||'%%EOF'||chr(10),'UTF8');
END $$;

CREATE FUNCTION public.rpc_delivery_download_income_annex(p_tenant_id uuid,p_cfdi_id uuid,p_revision bigint DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE annex private.multifolio_revisions%ROWTYPE; company uuid; current_revision bigint;
BEGIN
 IF auth.uid() IS NULL OR NOT private.delivery_required(p_tenant_id)
  OR NOT private.delivery_cap(p_tenant_id,'billing.document.read')
  OR NOT private.delivery_cap(p_tenant_id,'financial.full.read')
  OR cardinality(private.delivery_company_ids()) IS DISTINCT FROM 1
  OR NOT COALESCE(private.delivery_root_company(p_tenant_id,'billing_cfdi',p_cfdi_id)=(private.delivery_company_ids())[1],false)
  OR private.fiscal02_is_lab_entity('cfdi',p_cfdi_id)
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 company:=(private.delivery_company_ids())[1];
 SELECT * INTO annex FROM private.multifolio_revisions r
  WHERE r.tenant_id=p_tenant_id AND r.company_id=company AND r.cfdi_id=p_cfdi_id
   AND (p_revision IS NULL OR r.revision=p_revision) ORDER BY r.revision DESC LIMIT 1 FOR UPDATE;
 IF NOT FOUND AND p_revision IS NULL THEN
  -- Snapshot pre-existing links only upon the first authorized download.
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_tenant_id::text,7007));
  SELECT max(revision) INTO current_revision FROM private.multifolio_revisions WHERE cfdi_id=p_cfdi_id;
  IF current_revision IS NULL AND EXISTS (
   SELECT FROM public.operation_billing b JOIN public.operations o ON (o.id,o.tenant_id)=(b.operation_id,b.tenant_id)
   WHERE b.linked_cfdi_id=p_cfdi_id AND b.tenant_id=p_tenant_id AND b.status='issued'
    AND o.company_id=company AND o.company_classification_status='resolved'
  ) THEN current_revision:=private.multifolio_append_revision(p_tenant_id,company,p_cfdi_id,auth.uid()); END IF;
  SELECT * INTO annex FROM private.multifolio_revisions r
  WHERE r.tenant_id=p_tenant_id AND r.company_id=company AND r.cfdi_id=p_cfdi_id AND r.revision=current_revision FOR UPDATE;
 END IF;
 IF NOT FOUND THEN RETURN jsonb_build_object('error','annex_not_available'); END IF;
 IF annex.pdf IS NULL THEN
  annex.pdf:=private.multifolio_render_pdf(annex.details,annex.revision);
  UPDATE private.multifolio_revisions SET pdf=annex.pdf WHERE cfdi_id=annex.cfdi_id AND revision=annex.revision;
 END IF;
 RETURN jsonb_build_object('revision',annex.revision,'pdf_base64',encode(annex.pdf,'base64'));
EXCEPTION WHEN character_not_in_repertoire OR untranslatable_character THEN
 RETURN jsonb_build_object('error','annex_generation_failed');
END $$;

REVOKE ALL ON FUNCTION private.multifolio_render_pdf(jsonb,bigint),
 public.rpc_delivery_confirm_income_links(uuid,uuid,uuid[],text,bigint),
 public.rpc_delivery_correct_income_link(uuid,uuid,uuid,uuid[],text,text,bigint),
 public.rpc_delivery_income_accounting_review(uuid,uuid),
 public.rpc_delivery_find_income_replacement(uuid,uuid,uuid),
 public.rpc_delivery_resolve_income_review(uuid,uuid,uuid,text,text),
 public.rpc_delivery_download_income_annex(uuid,uuid,bigint)
FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_delivery_confirm_income_links(uuid,uuid,uuid[],text,bigint),
 public.rpc_delivery_correct_income_link(uuid,uuid,uuid,uuid[],text,text,bigint),
 public.rpc_delivery_income_accounting_review(uuid,uuid),
 public.rpc_delivery_find_income_replacement(uuid,uuid,uuid),
 public.rpc_delivery_resolve_income_review(uuid,uuid,uuid,text,text),
 public.rpc_delivery_download_income_annex(uuid,uuid,bigint) TO authenticated;

-- Take the same ordering as link/correction before a state transition uses Billing.
CREATE FUNCTION private.multifolio_close_blocked(p_tenant uuid,p_company uuid,p_operation uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE cfdi uuid;
BEGIN
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_tenant::text,7007));
 SELECT b.linked_cfdi_id INTO cfdi FROM public.operation_billing b
 WHERE b.operation_id=p_operation AND b.tenant_id=p_tenant;
 IF cfdi IS NULL THEN RETURN false; END IF;
 PERFORM f.id FROM public.billing_cfdis f
 WHERE f.id=cfdi AND f.tenant_id=p_tenant AND f.company_id=p_company AND f.fiscal_status<>'cancellation_requested'
 FOR SHARE;
 RETURN NOT FOUND OR private.multifolio_cfdi_blocked(p_tenant,cfdi);
END $$;
REVOKE ALL ON FUNCTION private.multifolio_close_blocked(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.multifolio_close_blocked(uuid,uuid,uuid) TO rotero_delivery_capture_owner;
GRANT CREATE ON SCHEMA public TO rotero_delivery_capture_owner;
SET LOCAL ROLE rotero_delivery_capture_owner;
DO $transition$
DECLARE definition text;
BEGIN
 SELECT pg_catalog.pg_get_functiondef('public.rpc_delivery_operation_action(uuid,uuid,text,jsonb,uuid,bigint)'::regprocedure)
  INTO STRICT definition;
 IF position(' IF op.workflow_revision<>p_expected_revision' IN definition)=0
  OR position(' SELECT id,tenant_id,company_id,workflow_revision INTO op FROM public.operations WHERE id=p_operation_id AND tenant_id=p_tenant_id FOR UPDATE;' IN definition)=0
 THEN RAISE EXCEPTION 'unreviewed operation transition'; END IF;
 definition:=replace(definition,
  ' SELECT id,tenant_id,company_id,workflow_revision INTO op FROM public.operations WHERE id=p_operation_id AND tenant_id=p_tenant_id FOR UPDATE;',
  $guard$ IF p_action='transition' AND p_payload->>'to_status'='closed'
   AND private.multifolio_close_blocked(p_tenant_id,op.company_id,p_operation_id)
  THEN RETURN jsonb_build_object('error','multifolio_under_review');
  END IF;
  SELECT id,tenant_id,company_id,workflow_revision INTO op FROM public.operations WHERE id=p_operation_id AND tenant_id=p_tenant_id FOR UPDATE;$guard$);
 EXECUTE definition;
END $transition$;
SET LOCAL ROLE postgres;
REVOKE CREATE ON SCHEMA public FROM rotero_delivery_capture_owner;

-- Collection and correction take the same advisory lock before either can inspect a balance.
DO $payment$
DECLARE definition text; marker text:=' RETURN private.delivery_record_receivable_payment(p_tenant_id,p_payload||jsonb_build_object(''prepare_complement'',false));';
BEGIN
 SELECT pg_catalog.pg_get_functiondef('public.rpc_delivery_record_receivable_payment(uuid,jsonb)'::regprocedure) INTO STRICT definition;
 IF position(marker IN definition)=0 THEN RAISE EXCEPTION 'unreviewed receivable payment'; END IF;
 definition:=replace(definition,marker,
 $guard$ PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_tenant_id::text,7007));
 IF private.multifolio_receivable_blocked(p_tenant_id,id) THEN RETURN jsonb_build_object('error','multifolio_under_review'); END IF;
 $guard$||marker);
 EXECUTE definition;
END $payment$;

-- Also protect collection through existing alternate entry points, with the
-- canonical invoice row locked by their payment routines.
CREATE FUNCTION private.multifolio_guard_payment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.multifolio_receivable_blocked(NEW.tenant_id,NEW.invoice_id)
 THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='multifolio_under_review'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.multifolio_guard_payment() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER multifolio_guard_payment BEFORE INSERT ON public.finance_payments
 FOR EACH ROW EXECUTE FUNCTION private.multifolio_guard_payment();

COMMIT;
