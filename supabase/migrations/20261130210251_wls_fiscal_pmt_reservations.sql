-- Private PMT reservations. Configuring an approved series and consuming this
-- function from a fiscal action are separate from deploying the reservation schema.
BEGIN;

SELECT set_config('wls.pmt_add_tenant_reference',
 (NOT has_column_privilege('postgres','public.companies','tenant_id','REFERENCES'))::text,true);
SELECT set_config('wls.pmt_add_company_reference',
 (NOT has_column_privilege('postgres','public.companies','id','REFERENCES'))::text,true);
SET LOCAL ROLE rotero_company_access_owner;
DO $$
BEGIN
 IF current_setting('wls.pmt_add_tenant_reference')::boolean THEN
  GRANT REFERENCES (tenant_id) ON public.companies TO postgres;
 END IF;
 IF current_setting('wls.pmt_add_company_reference')::boolean THEN
  GRANT REFERENCES (id) ON public.companies TO postgres;
 END IF;
END $$;
SET LOCAL ROLE postgres;

CREATE TABLE private.wls_pmt_series (
 tenant_id uuid NOT NULL,
 company_id uuid NOT NULL,
 issuer_rfc text NOT NULL CHECK (issuer_rfc ~ '^[A-ZÑ&]{3,4}[0-9]{6}[A-Z0-9]{3}$'),
 serie text NOT NULL CHECK (serie ~ '^[A-Z0-9]{1,25}$'),
 next_folio bigint NOT NULL CHECK (next_folio BETWEEN 1 AND 100000000000),
 approval_reference text NOT NULL CHECK (length(btrim(approval_reference)) BETWEEN 1 AND 240),
 PRIMARY KEY (issuer_rfc,serie),
 UNIQUE (tenant_id,company_id,issuer_rfc,serie),
 FOREIGN KEY (tenant_id,company_id) REFERENCES public.companies(tenant_id,id)
);

SET LOCAL ROLE rotero_company_access_owner;
DO $$
BEGIN
 IF current_setting('wls.pmt_add_tenant_reference')::boolean THEN
  REVOKE REFERENCES (tenant_id) ON public.companies FROM postgres;
 END IF;
 IF current_setting('wls.pmt_add_company_reference')::boolean THEN
  REVOKE REFERENCES (id) ON public.companies FROM postgres;
 END IF;
END $$;
SET LOCAL ROLE postgres;

CREATE TABLE private.wls_pmt_reservations (
 cfdi_id uuid PRIMARY KEY REFERENCES public.billing_cfdis(id),
 tenant_id uuid NOT NULL,
 company_id uuid NOT NULL,
 issuer_rfc text NOT NULL,
 serie text NOT NULL,
 folio bigint NOT NULL CHECK (folio BETWEEN 1 AND 99999999999),
 request_id uuid NOT NULL,
 request_sha256 text NOT NULL CHECK (request_sha256 ~ '^[0-9a-f]{64}$'),
 reserved_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 UNIQUE (issuer_rfc,serie,folio),
 UNIQUE (tenant_id,company_id,request_id),
 FOREIGN KEY (tenant_id,company_id,issuer_rfc,serie)
  REFERENCES private.wls_pmt_series(tenant_id,company_id,issuer_rfc,serie)
);
ALTER TABLE private.wls_pmt_series ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_pmt_reservations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.wls_pmt_series,private.wls_pmt_reservations FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER wls_pmt_reservations_immutable BEFORE UPDATE OR DELETE ON private.wls_pmt_reservations
 FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();

CREATE FUNCTION private.wls_reserve_pmt_folio(
 p_tenant uuid, p_company uuid, p_cfdi uuid, p_request uuid, p_serie text, p_request_sha256 text
) RETURNS private.wls_pmt_reservations
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE
 draft public.billing_cfdis;
 reservation private.wls_pmt_reservations;
 upcoming bigint;
BEGIN
 IF p_tenant IS NULL OR p_company IS NULL OR p_cfdi IS NULL OR p_request IS NULL
    OR p_serie IS NULL OR p_serie !~ '^[A-Z0-9]{1,25}$'
    OR p_request_sha256 IS NULL OR p_request_sha256 !~ '^[0-9a-f]{64}$'
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='invalid_pmt_reservation'; END IF;

 -- Reserve from an unbound draft before a downstream worker assigns the fiscal origin.
 -- Lock the draft before the series to serialize allocation and retry.
 SELECT * INTO draft FROM public.billing_cfdis
 WHERE id=p_cfdi AND tenant_id=p_tenant AND company_id=p_company
   AND company_classification_status='resolved' AND has_complemento_pago
 FOR UPDATE;
 IF NOT FOUND
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='pmt_draft_scope_mismatch'; END IF;

 SELECT * INTO reservation FROM private.wls_pmt_reservations WHERE cfdi_id=p_cfdi;
 IF FOUND THEN
  IF ROW(reservation.tenant_id,reservation.company_id,reservation.issuer_rfc,reservation.serie,
          reservation.request_id,reservation.request_sha256)
   IS DISTINCT FROM ROW(p_tenant,p_company,draft.rfc_emisor,p_serie,p_request,p_request_sha256)
   OR NOT ((draft.fiscal_environment IS NULL AND draft.fiscal_provider IS NULL)
    OR ROW(draft.fiscal_environment,draft.fiscal_provider) IS NOT DISTINCT FROM ROW('production','facturama'))
  THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='pmt_reservation_conflict'; END IF;
  RETURN reservation;
 END IF;
 IF draft.status<>'draft' OR draft.uuid IS NOT NULL OR draft.folio IS NOT NULL
    OR draft.fiscal_environment IS NOT NULL OR draft.fiscal_provider IS NOT NULL
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='pmt_draft_already_numbered'; END IF;

 SELECT s.next_folio INTO upcoming FROM private.wls_pmt_series s
 WHERE (s.tenant_id,s.company_id,s.issuer_rfc,s.serie)=(p_tenant,p_company,draft.rfc_emisor,p_serie)
 FOR UPDATE;
 IF NOT FOUND
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='pmt_series_not_configured'; END IF;
 IF upcoming>99999999999
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='pmt_series_exhausted'; END IF;

 INSERT INTO private.wls_pmt_reservations(cfdi_id,tenant_id,company_id,issuer_rfc,serie,folio,request_id,request_sha256)
 VALUES(p_cfdi,p_tenant,p_company,draft.rfc_emisor,p_serie,upcoming,p_request,p_request_sha256)
 RETURNING * INTO reservation;
 UPDATE private.wls_pmt_series SET next_folio=upcoming+1 WHERE issuer_rfc=draft.rfc_emisor AND serie=p_serie;
 RETURN reservation;
END $$;

REVOKE ALL ON FUNCTION private.wls_reserve_pmt_folio(uuid,uuid,uuid,uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
