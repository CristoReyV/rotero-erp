-- An explicit issuer and an approved frozen case are both required.
-- This migration activates no profiles, cases or credentials.
BEGIN;

SET LOCAL ROLE rotero_fiscal_policy_owner;
ALTER TABLE private.fiscal_document_origins DROP CONSTRAINT fiscal_document_origins_check;
ALTER TABLE private.fiscal_document_origins ADD CONSTRAINT fiscal_document_origins_check CHECK(
 (provider_code='facturama' AND environment='sandbox' AND credential_profile='facturama_sandbox_lab_v1')
 OR (provider_code='facturama' AND environment='production' AND credential_profile='facturama_production_v1')
 OR (provider_code='soft_management' AND environment='sandbox' AND credential_profile='soft_management_sandbox_v1')
 OR (provider_code='soft_management' AND environment='production' AND credential_profile='soft_management_production_v1'));
GRANT SELECT,INSERT ON private.fiscal_document_origins TO postgres;
GRANT INSERT,SELECT ON private.fiscal_stamp_lanes TO postgres;
GRANT UPDATE (state,updated_at) ON private.fiscal_stamp_lanes TO postgres;
SET LOCAL ROLE postgres;

CREATE TABLE private.wls_facturama_issuers(
 tenant_id uuid NOT NULL, company_id uuid NOT NULL, issuer_rfc text NOT NULL,
 legal_name text NOT NULL CHECK(length(btrim(legal_name))>0),
 fiscal_regime text NOT NULL CHECK(fiscal_regime ~ '^[0-9]{3}$'),
 expedition_place text NOT NULL CHECK(expedition_place ~ '^[0-9]{5}$'),
 income_series text NOT NULL CHECK(income_series ~ '^[A-Z0-9]{1,25}$'),
 payment_series text NOT NULL CHECK(payment_series ~ '^[A-Z0-9]{1,25}$'),
 secret_prefix text NOT NULL CHECK(secret_prefix ~ '^FACTURAMA_PROD_[A-Z0-9]{1,24}$'),
 approval_reference text NOT NULL CHECK(length(btrim(approval_reference))>0),
 enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(tenant_id,company_id),
 UNIQUE(tenant_id,company_id,issuer_rfc),
 CHECK(income_series<>payment_series)
);
CREATE TABLE private.wls_facturama_approvals(
 cfdi_id uuid PRIMARY KEY REFERENCES public.billing_cfdis(id), tenant_id uuid NOT NULL, company_id uuid NOT NULL,
 issuer_rfc text NOT NULL, approval_reference text NOT NULL CHECK(length(btrim(approval_reference))>0),
 approved_by uuid NOT NULL REFERENCES auth.users(id),
 approved_until timestamptz NOT NULL,
 provider_payload jsonb NOT NULL CHECK(jsonb_typeof(provider_payload)='object'),
 FOREIGN KEY(tenant_id,company_id,issuer_rfc) REFERENCES private.wls_facturama_issuers(tenant_id,company_id,issuer_rfc),
 CHECK(coalesce(provider_payload->>'CfdiType','') IN ('I','P')
  AND coalesce(provider_payload->>'Serie','') ~ '^[A-Z0-9]{1,25}$'
  AND coalesce(provider_payload->>'Folio','') ~ '^[A-Z0-9-]{1,40}$')
);
CREATE UNIQUE INDEX wls_facturama_fiscal_folio ON private.wls_facturama_approvals(
 issuer_rfc,(provider_payload->>'Serie'),(provider_payload->>'Folio'));
CREATE TABLE private.wls_facturama_cancel_approvals(
 cfdi_id uuid PRIMARY KEY REFERENCES private.wls_facturama_approvals(cfdi_id),
 approved_by uuid NOT NULL REFERENCES auth.users(id), approved_until timestamptz NOT NULL,
 approval_reference text NOT NULL CHECK(length(btrim(approval_reference))>0),
 motive text NOT NULL CHECK(motive IN ('01','02','03','04')),
 replacement_cfdi_id uuid REFERENCES private.wls_facturama_approvals(cfdi_id),
 CHECK((motive='01')=(replacement_cfdi_id IS NOT NULL) AND replacement_cfdi_id IS DISTINCT FROM cfdi_id)
);
CREATE TABLE private.wls_facturama_state(
 cfdi_id uuid PRIMARY KEY REFERENCES private.wls_facturama_approvals(cfdi_id),
 request_id uuid NOT NULL REFERENCES public.fiscal_requests(id),
 phase text NOT NULL CHECK(phase IN ('stamp_uncertain','stamped','cancel_uncertain','cancelled')),
 lease uuid, lease_actor uuid, lease_until timestamptz,
 xml_path text, xml_sha256 text CHECK(xml_sha256 ~ '^[0-9a-f]{64}$')
);
CREATE TABLE private.wls_facturama_payment_claims(
 payment_id uuid PRIMARY KEY REFERENCES public.finance_payments(id),
 cfdi_id uuid NOT NULL REFERENCES private.wls_facturama_approvals(cfdi_id)
);
ALTER TABLE private.wls_facturama_issuers ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_facturama_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_facturama_cancel_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_facturama_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_facturama_payment_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.wls_facturama_issuers,private.wls_facturama_approvals,private.wls_facturama_cancel_approvals,
 private.wls_facturama_state,private.wls_facturama_payment_claims FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER wls_facturama_approvals_immutable BEFORE UPDATE OR DELETE ON private.wls_facturama_approvals
 FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();
CREATE TRIGGER wls_facturama_cancel_approvals_immutable BEFORE UPDATE OR DELETE ON private.wls_facturama_cancel_approvals
 FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();
CREATE TRIGGER wls_facturama_payment_claims_immutable BEFORE UPDATE OR DELETE ON private.wls_facturama_payment_claims
 FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();

SELECT set_config('wls.new_issuer_private_create',
 (NOT has_schema_privilege('rotero_company_access_owner','private','CREATE'))::text,true);
DO $$
BEGIN
 IF current_setting('wls.new_issuer_private_create')::boolean
 THEN GRANT CREATE ON SCHEMA private TO rotero_company_access_owner; END IF;
END $$;
SET LOCAL ROLE rotero_company_access_owner;
CREATE FUNCTION private.wls_registered_issuer(p_tenant uuid,p_company uuid,p_rfc text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT FROM public.companies WHERE id=p_company AND tenant_id=p_tenant
  AND status='active' AND rfc_normalized=p_rfc)
$$;
REVOKE ALL ON FUNCTION private.wls_registered_issuer(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.wls_registered_issuer(uuid,uuid,text) TO postgres;
SET LOCAL ROLE postgres;
DO $$
BEGIN
 IF current_setting('wls.new_issuer_private_create')::boolean
 THEN REVOKE CREATE ON SCHEMA private FROM rotero_company_access_owner; END IF;
END $$;

CREATE FUNCTION public.rpc_wls_fiscal_production_work(p_tenant uuid,p_company uuid,p_cfdi uuid,p_actor uuid,
 p_identity_issuer text,p_action text,p_data jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
 c public.billing_cfdis; replacement public.billing_cfdis; original public.billing_cfdis;
 issuer private.wls_facturama_issuers; approval private.wls_facturama_approvals;
 cancel_approval private.wls_facturama_cancel_approvals; state private.wls_facturama_state;
 document_origin private.fiscal_document_origins; payload jsonb; result jsonb; new_request_id uuid;
 send_remote boolean:=false; action_cap text; lease_id uuid; xml_expected_path text; file_id uuid; evidence_id uuid;
 payment_entry jsonb; xml_bytes integer;
BEGIN
 IF p_actor IS NULL OR p_identity_issuer IS NULL OR p_action IS NULL THEN
  RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='fiscal_forbidden'; END IF;
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'iss',p_identity_issuer)::text,true);
 action_cap:=CASE CASE WHEN p_action='config' THEN p_data->>'action' ELSE p_action END
  WHEN 'issue' THEN 'fiscal.issue' WHEN 'cancel' THEN 'fiscal.cancel' ELSE 'fiscal.read' END;
 IF NOT private.delivery_required(p_tenant) OR NOT public.tanda1_user_has_role(p_tenant,ARRAY['admin','finance'])
  OR NOT private.multi05_has_company_capability(p_tenant,p_company,'financial.full.read')
  OR NOT private.multi05_has_company_capability(p_tenant,p_company,'fiscal.read')
  OR NOT private.multi05_has_company_capability(p_tenant,p_company,action_cap)
 THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='fiscal_forbidden'; END IF;
 SELECT * INTO c FROM public.billing_cfdis WHERE id=p_cfdi AND tenant_id=p_tenant AND company_id=p_company
   AND company_classification_status='resolved' FOR UPDATE;
 SELECT * INTO approval FROM private.wls_facturama_approvals WHERE cfdi_id=c.id AND tenant_id=p_tenant AND company_id=p_company;
 SELECT * INTO issuer FROM private.wls_facturama_issuers WHERE tenant_id=p_tenant AND company_id=p_company AND enabled;
 IF c.id IS NULL OR issuer.company_id IS NULL OR approval.cfdi_id IS NULL OR c.rfc_emisor IS DISTINCT FROM issuer.issuer_rfc
  OR NOT private.wls_registered_issuer(p_tenant,p_company,c.rfc_emisor)
 THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='fiscal_forbidden'; END IF;
 payload:=approval.provider_payload;
 IF payload->'Issuer'->>'Rfc' IS DISTINCT FROM c.rfc_emisor OR payload->'Receiver'->>'Rfc' IS DISTINCT FROM c.rfc_receptor
  OR payload->>'Serie' IS DISTINCT FROM (CASE payload->>'CfdiType' WHEN 'I' THEN issuer.income_series WHEN 'P' THEN issuer.payment_series END)
 THEN RETURN jsonb_build_object('error','fiscal_case_mismatch'); END IF;
 IF p_action='config' THEN RETURN jsonb_build_object('payload',payload,'secret_prefix',issuer.secret_prefix,
  'issuer',jsonb_build_object('Rfc',issuer.issuer_rfc,'Name',issuer.legal_name,'FiscalRegime',issuer.fiscal_regime),
  'expedition_place',issuer.expedition_place); END IF;
 SELECT * INTO state FROM private.wls_facturama_state WHERE cfdi_id=c.id FOR UPDATE;
 SELECT * INTO document_origin FROM private.fiscal_document_origins WHERE cfdi_id=c.id;
 IF document_origin.cfdi_id IS NOT NULL AND (document_origin.provider_code,document_origin.environment,document_origin.credential_profile)
  IS DISTINCT FROM ROW('facturama','production','facturama_production_v1')
 THEN RETURN jsonb_build_object('error','fiscal_origin_conflict'); END IF;

 IF p_action IN ('issue','cancel','status') THEN
  IF state.lease_until>now() THEN RETURN jsonb_build_object('busy',true); END IF;
  IF p_action='issue' AND state.cfdi_id IS NULL THEN
   IF approval.approved_until<=now() OR c.status<>'draft' OR c.fiscal_status NOT IN ('draft','ready_for_api')
    OR c.uuid IS NOT NULL OR c.xml_document_file_id IS NOT NULL OR c.fiscal_snapshot IS NOT NULL
    OR document_origin.cfdi_id IS NOT NULL
   THEN RETURN jsonb_build_object('error','fiscal_case_not_approved'); END IF;
   IF payload->>'CfdiType'='P' THEN
    IF NOT c.has_complemento_pago OR NOT private.multi05_has_company_capability(p_tenant,p_company,'fiscal.payment')
     OR NOT EXISTS(SELECT FROM private.wls_pmt_reservations r WHERE r.cfdi_id=c.id AND r.tenant_id=p_tenant AND r.company_id=p_company
      AND r.issuer_rfc=c.rfc_emisor AND r.serie=payload->>'Serie' AND r.folio::text=payload->>'Folio'
      AND r.request_sha256=encode(sha256(convert_to((payload-'Folio')::text,'UTF8')),'hex'))
    THEN RETURN jsonb_build_object('error','pmt_reservation_required'); END IF;
    payment_entry:=payload#>'{Complemento,Payments,0}';
    IF jsonb_typeof(payment_entry->'RelatedDocuments') IS DISTINCT FROM 'array'
     OR (SELECT count(*) FROM public.billing_payment_complements k WHERE k.cfdi_id=c.id AND k.tenant_id=p_tenant AND k.status='ready')
      <>jsonb_array_length(payment_entry->'RelatedDocuments')
     OR EXISTS (
      SELECT FROM jsonb_array_elements(payment_entry->'RelatedDocuments') AS applications(entry)
      WHERE NOT EXISTS(
       SELECT FROM public.billing_payment_complements k
       JOIN public.finance_payments p ON p.id=k.finance_payment_id AND p.tenant_id=p_tenant AND p.invoice_id=k.finance_invoice_id
       JOIN public.finance_invoices i ON i.id=p.invoice_id AND i.tenant_id=p_tenant AND i.company_id=p_company
        AND i.company_classification_status='resolved' AND i.direction='ar' AND i.currency='MXN'
       JOIN public.billing_cfdis b ON b.id=i.linked_cfdi_id AND b.tenant_id=p_tenant AND b.company_id=p_company
        AND b.company_classification_status='resolved' AND b.fiscal_status='stamped'
       CROSS JOIN LATERAL (
        SELECT count(*) AS paid_count,coalesce(sum(pp.amount),0) AS paid_amount
        FROM public.finance_payments pp WHERE pp.invoice_id=i.id AND pp.tenant_id=p_tenant
         AND (pp.paid_at,pp.created_at,pp.id)<(p.paid_at,p.created_at,p.id)
       ) prior
       WHERE k.cfdi_id=c.id AND k.tenant_id=p_tenant AND k.status='ready'
        AND lower(b.uuid)=lower(applications.entry->>'Uuid') AND b.rfc_emisor=c.rfc_emisor AND b.rfc_receptor=c.rfc_receptor
        AND p.method='transfer' AND p.currency='MXN' AND p.amount=(applications.entry->>'AmountPaid')::numeric
        AND k.amount=p.amount AND k.currency=p.currency AND k.payment_date=p.paid_at
        AND p.paid_at AT TIME ZONE 'America/Mexico_City'=(payment_entry->>'Date')::timestamp
        AND prior.paid_count+1=(applications.entry->>'PartialityNumber')::integer
        AND i.amount-prior.paid_amount=(applications.entry->>'PreviousBalanceAmount')::numeric
        AND i.amount-prior.paid_amount-p.amount=(applications.entry->>'ImpSaldoInsoluto')::numeric
        AND NOT EXISTS(SELECT FROM public.billing_credit_notes n WHERE n.tenant_id=p_tenant
          AND n.finance_invoice_id=i.id AND n.status='applied')
      )
     ) THEN RETURN jsonb_build_object('error','fiscal_payment_not_reconciled'); END IF;
    INSERT INTO private.wls_facturama_payment_claims(payment_id,cfdi_id)
    SELECT k.finance_payment_id,c.id FROM public.billing_payment_complements k
    WHERE k.cfdi_id=c.id AND k.tenant_id=p_tenant AND k.status='ready';
   ELSIF c.has_complemento_pago OR payload->>'CfdiType' IS DISTINCT FROM 'I'
      OR (SELECT sum((line->>'Total')::numeric) FROM jsonb_array_elements(payload->'Items') line) IS DISTINCT FROM c.total
   THEN RETURN jsonb_build_object('error','fiscal_case_mismatch'); END IF;
   IF payload->>'CfdiType'='I' AND (
    SELECT count(*) FROM public.billing_documents d JOIN public.customers u ON u.id=d.customer_id AND u.tenant_id=p_tenant
    WHERE d.tenant_id=p_tenant AND d.company_id=p_company AND d.company_classification_status='resolved'
     AND d.linked_cfdi_id=c.id AND d.document_direction='ingreso' AND d.document_type='cfdi_ingreso'
     AND d.status IN ('draft','ready_for_api','queued') AND upper(btrim(u.tax_id))=c.rfc_receptor
   )<>1 THEN RETURN jsonb_build_object('error','canonical_billing_document_required'); END IF;
   IF payload ? 'Relations' THEN
    SELECT * INTO original FROM public.billing_cfdis b WHERE b.tenant_id=p_tenant AND b.company_id=p_company
      AND lower(b.uuid)=lower(payload#>>'{Relations,Cfdis,0,Uuid}') AND b.rfc_emisor=c.rfc_emisor
      AND b.rfc_receptor=c.rfc_receptor AND b.fiscal_status='stamped' AND NOT b.has_complemento_pago;
    IF NOT FOUND THEN RETURN jsonb_build_object('error','fiscal_substitution_mismatch'); END IF;
   END IF;
   INSERT INTO private.fiscal_document_origins(cfdi_id,tenant_id,company_id,provider_code,environment,credential_profile)
   VALUES(c.id,p_tenant,p_company,'facturama','production','facturama_production_v1');
   INSERT INTO private.fiscal_stamp_lanes(cfdi_id,provider_code,environment,credential_profile,state)
   VALUES(c.id,'facturama','production','facturama_production_v1','uncertain');
   UPDATE public.billing_cfdis SET fiscal_provider='facturama',fiscal_status='ready_for_api',
    fiscal_snapshot=jsonb_build_object('schema','rotero.wls-production-case','company_id',p_company,
     'approval_reference',approval.approval_reference,'payload_sha256',encode(sha256(convert_to(payload::text,'UTF8')),'hex')),
    fiscal_snapshot_created_at=now() WHERE id=c.id;
   UPDATE public.billing_cfdis SET fiscal_status='queued' WHERE id=c.id;
   UPDATE public.billing_cfdis SET fiscal_status='submitting' WHERE id=c.id;
   UPDATE public.billing_cfdis SET fiscal_status='processing' WHERE id=c.id;
   INSERT INTO public.fiscal_requests(tenant_id,billing_cfdi_id,request_type,status,idempotency_key,payload_snapshot,requested_by,max_attempts)
    VALUES(p_tenant,c.id,'stamp','processing',encode(sha256(convert_to(payload::text,'UTF8')),'hex'),
     jsonb_build_object('company_id',p_company,'approval_reference',approval.approval_reference),p_actor,1)
    RETURNING id INTO new_request_id;
   INSERT INTO private.wls_facturama_state(cfdi_id,request_id,phase) VALUES(c.id,new_request_id,'stamp_uncertain') RETURNING * INTO state;
   send_remote:=true;
  ELSIF p_action='cancel' AND state.phase='stamped' THEN
   SELECT * INTO cancel_approval FROM private.wls_facturama_cancel_approvals WHERE cfdi_id=c.id AND approved_until>now();
   IF NOT FOUND THEN RETURN jsonb_build_object('error','fiscal_cancellation_not_approved'); END IF;
   IF EXISTS(SELECT FROM public.billing_payment_complements k JOIN public.finance_invoices i ON i.id=k.finance_invoice_id
     WHERE k.tenant_id=p_tenant AND i.tenant_id=p_tenant AND i.linked_cfdi_id=c.id AND k.status='issued')
   THEN RETURN jsonb_build_object('error','active_rep_requires_reconciliation'); END IF;
   IF cancel_approval.motive='01' THEN
    SELECT b.* INTO replacement FROM public.billing_cfdis b
    JOIN private.wls_facturama_state s ON s.cfdi_id=b.id AND s.phase='stamped'
    JOIN private.wls_facturama_approvals a ON a.cfdi_id=b.id
    WHERE b.id=cancel_approval.replacement_cfdi_id AND b.tenant_id=p_tenant AND b.company_id=p_company
     AND b.rfc_emisor=c.rfc_emisor AND b.rfc_receptor=c.rfc_receptor AND b.fiscal_status='stamped'
     AND lower(a.provider_payload#>>'{Relations,Cfdis,0,Uuid}')=lower(c.uuid);
    IF NOT FOUND THEN RETURN jsonb_build_object('error','fiscal_substitution_mismatch'); END IF;
   END IF;
   INSERT INTO public.fiscal_requests(tenant_id,billing_cfdi_id,request_type,status,idempotency_key,payload_snapshot,requested_by,max_attempts)
    VALUES(p_tenant,c.id,'cancel','processing',encode(sha256(convert_to(c.id::text||':cancel','UTF8')),'hex'),
     jsonb_build_object('company_id',p_company,'motive',cancel_approval.motive,'replacement_uuid',replacement.uuid),p_actor,1)
    RETURNING id INTO new_request_id;
   UPDATE private.wls_facturama_state SET phase='cancel_uncertain',request_id=new_request_id WHERE cfdi_id=c.id;
   state.phase:='cancel_uncertain';
   UPDATE public.billing_cfdis SET fiscal_status='cancellation_requested' WHERE id=c.id;
   send_remote:=true;
  ELSIF state.cfdi_id IS NULL THEN
   RETURN jsonb_build_object('error','fiscal_operation_not_started');
  ELSIF state.phase IN ('stamped','cancelled') THEN
   RETURN jsonb_build_object('status',state.phase);
  END IF;
  lease_id:=gen_random_uuid();
  UPDATE private.wls_facturama_state SET lease=lease_id,lease_actor=p_actor,lease_until=now()+interval '3 minutes' WHERE cfdi_id=c.id;
  RETURN jsonb_build_object('lease',lease_id,'phase',state.phase,'send_remote',send_remote,'provider_id',c.provider_document_id,
   'fiscal_uuid',c.uuid,'payload',payload,'secret_prefix',issuer.secret_prefix,'motive',cancel_approval.motive,'replacement_uuid',replacement.uuid,
   'issuer',jsonb_build_object('Rfc',issuer.issuer_rfc,'Name',issuer.legal_name,'FiscalRegime',issuer.fiscal_regime),
   'expedition_place',issuer.expedition_place);
 END IF;

 IF state.lease IS NULL OR state.lease_actor IS DISTINCT FROM p_actor OR state.lease_until<=now()
  OR state.lease IS DISTINCT FROM (p_data->>'lease')::uuid
 THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='stale_fiscal_lease'; END IF;
 IF p_action='identified' AND state.phase='stamp_uncertain' THEN
  IF coalesce(p_data->>'provider_id','') !~ '^[A-Za-z0-9_-]{1,150}$' OR
   (c.provider_document_id IS NOT NULL AND c.provider_document_id IS DISTINCT FROM p_data->>'provider_id')
  THEN RETURN jsonb_build_object('error','fiscal_origin_conflict'); END IF;
  UPDATE public.billing_cfdis SET provider_document_id=p_data->>'provider_id' WHERE id=c.id;
  RETURN jsonb_build_object('ok',true);
 ELSIF p_action='verified' AND state.phase='stamp_uncertain' THEN
  xml_expected_path:=p_tenant||'/billing_cfdi/'||c.id||'/fiscal-production/invoice.xml';
  xml_bytes:=(p_data->>'bytes')::integer;
  IF c.provider_document_id IS NULL OR c.provider_document_id IS DISTINCT FROM p_data->>'provider_id'
   OR p_data->>'path' IS DISTINCT FROM xml_expected_path OR coalesce(p_data->>'sha256','') !~ '^[a-f0-9]{64}$'
   OR coalesce(p_data->>'uuid','') !~* '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
   OR xml_bytes IS NULL OR xml_bytes NOT BETWEEN 1 AND 2000000
   OR NOT EXISTS(SELECT FROM storage.objects WHERE bucket_id='tenant-documents' AND name=xml_expected_path)
  THEN RETURN jsonb_build_object('error','fiscal_xml_not_verified'); END IF;
  INSERT INTO public.document_files(tenant_id,storage_path,file_name,mime_type,size_bytes,checksum_sha256,
   file_kind,source_module,source_entity_type,source_entity_id,uploaded_by)
  VALUES(p_tenant,xml_expected_path,'invoice.xml','application/xml',xml_bytes,p_data->>'sha256',
   'fiscal_xml','billing','billing_cfdi',c.id,p_actor) RETURNING id INTO file_id;
  INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,access_class,evidence_reference,recorded_by)
  VALUES(p_tenant,'document_files',file_id,p_company,'financial','provider xml verified with immutable fiscal case',p_actor)
   RETURNING id INTO evidence_id;
  UPDATE public.document_files SET company_id=p_company,company_classification_event_id=evidence_id,company_classification_status='resolved',
   access_class='financial' WHERE id=file_id;
  result:=private.fiscal0_apply_provider_result(state.request_id,jsonb_build_object('outcome','stamped','provider_code','facturama',
     'provider_document_id',c.provider_document_id,'fiscal_uuid',p_data->>'uuid'));
  UPDATE public.billing_cfdis SET status='timbrado',xml_document_file_id=file_id,
   issued_at=(p_data->>'stamped_at')::timestamp AT TIME ZONE 'America/Mexico_City'
  WHERE id=c.id;
  UPDATE public.billing_documents SET status='stamped' WHERE tenant_id=p_tenant AND company_id=p_company
   AND linked_cfdi_id=c.id AND company_classification_status='resolved' AND status IN ('draft','ready_for_api','queued');
  UPDATE public.billing_payment_complements SET status='issued' WHERE tenant_id=p_tenant AND cfdi_id=c.id AND status='ready';
  UPDATE private.wls_facturama_state SET phase='stamped',xml_path=xml_expected_path,xml_sha256=p_data->>'sha256' WHERE cfdi_id=c.id;
  UPDATE private.fiscal_stamp_lanes SET state='completed',updated_at=now() WHERE cfdi_id=c.id;
 ELSIF p_action='cancelled' AND state.phase='cancel_uncertain' THEN
  IF c.uuid IS NULL OR c.uuid IS DISTINCT FROM p_data->>'uuid' OR c.provider_document_id IS DISTINCT FROM p_data->>'provider_id'
  THEN RETURN jsonb_build_object('error','fiscal_cancellation_mismatch'); END IF;
  result:=private.fiscal0_apply_provider_result(state.request_id,jsonb_build_object('outcome','cancelled','provider_code','facturama'));
  UPDATE public.billing_cfdis SET status='cancelado',cancelled_at=coalesce(cancelled_at,now()) WHERE id=c.id;
  UPDATE public.billing_payment_complements SET status='cancelled' WHERE tenant_id=p_tenant AND cfdi_id=c.id AND status='issued';
  UPDATE private.wls_facturama_state SET phase='cancelled' WHERE cfdi_id=c.id;
 ELSIF p_action<>'release' THEN RETURN jsonb_build_object('error','invalid_fiscal_action');
 END IF;
 IF result ? 'error' THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='fiscal_result_failed'; END IF;
 UPDATE private.wls_facturama_state SET lease=NULL,lease_actor=NULL,lease_until=NULL WHERE cfdi_id=c.id;
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.rpc_wls_fiscal_production_work(uuid,uuid,uuid,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_wls_fiscal_production_work(uuid,uuid,uuid,uuid,text,text,jsonb) TO service_role;
COMMIT;
