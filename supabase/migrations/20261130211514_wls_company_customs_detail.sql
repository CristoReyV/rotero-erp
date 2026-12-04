-- A pedimento is visible through a verified operation, with coherent lot
-- references on every descargo. No historical classification or grants are seeded.
BEGIN;

SET LOCAL ROLE rotero_company_access_owner;
DO $$
DECLARE previous_check text;
BEGIN
 SELECT pg_get_expr(conbin,conrelid) INTO STRICT previous_check
 FROM pg_constraint WHERE conrelid='public.membership_company_capabilities'::regclass
  AND conname='membership_company_capabilities_capability_code_check' AND contype='c';
 ALTER TABLE public.membership_company_capabilities DROP CONSTRAINT membership_company_capabilities_capability_code_check;
 EXECUTE format('ALTER TABLE public.membership_company_capabilities ADD CONSTRAINT membership_company_capabilities_capability_code_check CHECK ((%s) OR capability_code=''customs.read'')',previous_check);
END $$;
SET LOCAL ROLE postgres;

GRANT SELECT (id,tenant_id,pedimento_number,operation_id,aduana,regimen,status) ON public.customs_pedimentos
 TO rotero_delivery_scope_owner;
GRANT SELECT (id,tenant_id,pedimento_id,sequence_no,sku,lot_code,qty,unit,inventory_lot_id) ON public.customs_descargo_lines
 TO rotero_delivery_scope_owner;
CREATE POLICY wls_customs_pedimento_detail ON public.customs_pedimentos
 FOR SELECT TO rotero_delivery_scope_owner USING(true);
CREATE POLICY wls_customs_descargo_detail ON public.customs_descargo_lines
 FOR SELECT TO rotero_delivery_scope_owner USING(true);

CREATE FUNCTION public.rpc_wls_customs_pedimento(p_tenant_id uuid,p_company_id uuid,p_pedimento_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
 header jsonb;
BEGIN
 IF p_tenant_id IS NULL OR p_company_id IS NULL OR p_pedimento_id IS NULL
    OR NOT private.multi05_has_company_capability(p_tenant_id,p_company_id,'customs.read')
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;

 SELECT jsonb_build_object('id',p.id,'pedimento_number',p.pedimento_number,'operation_id',p.operation_id,
   'aduana',p.aduana,'regimen',p.regimen,'status',p.status) INTO header
 FROM public.customs_pedimentos p
 WHERE p.id=p_pedimento_id AND p.tenant_id=p_tenant_id AND p.operation_id IS NOT NULL
   AND private.delivery_root_company(p.tenant_id,'operation',p.operation_id)=p_company_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;

 -- A disputed or incomplete legacy association is a hold on the entire detail.
 IF EXISTS (
   SELECT FROM public.customs_descargo_lines l
   WHERE l.pedimento_id=p_pedimento_id
     AND (l.tenant_id IS DISTINCT FROM p_tenant_id OR l.inventory_lot_id IS NULL
      OR NOT EXISTS (
       SELECT FROM public.inventory_lots i
       WHERE i.id=l.inventory_lot_id AND i.tenant_id=p_tenant_id AND i.company_id=p_company_id
        AND i.company_classification_status='resolved' AND i.sku=l.sku AND i.unit=l.unit
        AND i.lot_code IS NOT DISTINCT FROM l.lot_code
      ))
 ) THEN RETURN jsonb_build_object('error','customs_classification_pending'); END IF;

 RETURN jsonb_build_object('pedimento',header,'descargos',coalesce((
  SELECT jsonb_agg(jsonb_build_object('id',l.id,'sequence_no',l.sequence_no,'sku',l.sku,'lot_code',l.lot_code,
    'qty',l.qty,'unit',l.unit) ORDER BY l.sequence_no,l.id)
  FROM public.customs_descargo_lines l WHERE l.tenant_id=p_tenant_id AND l.pedimento_id=p_pedimento_id
 ),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.rpc_wls_customs_pedimento(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_wls_customs_pedimento(uuid,uuid,uuid) TO authenticated;
DO $$
DECLARE
 can_create boolean:=has_schema_privilege('rotero_delivery_scope_owner','public','CREATE');
BEGIN
 IF NOT can_create THEN GRANT CREATE ON SCHEMA public TO rotero_delivery_scope_owner; END IF;
 ALTER FUNCTION public.rpc_wls_customs_pedimento(uuid,uuid,uuid) OWNER TO rotero_delivery_scope_owner;
 IF NOT can_create THEN REVOKE CREATE ON SCHEMA public FROM rotero_delivery_scope_owner; END IF;
END $$;

COMMIT;
