-- Audit and serialize quantity changes on classified lots. Product routes and
-- existing grants remain unchanged until the company-scoped workflows are adopted.
BEGIN;

ALTER TABLE public.inventory_lots ADD CONSTRAINT wls_inventory_lot_scope_key
 UNIQUE (tenant_id,company_id,id);

CREATE TABLE private.wls_stock_movements (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 tenant_id uuid NOT NULL,
 company_id uuid NOT NULL,
 lot_id uuid NOT NULL,
 request_id uuid NOT NULL,
 kind text NOT NULL CHECK (kind IN ('receipt','shipment','adjustment')),
 unit text NOT NULL,
 delta numeric(14,3) NOT NULL,
 quantity_before numeric(14,3) NOT NULL CHECK (quantity_before>=0),
 quantity_after numeric(14,3) NOT NULL CHECK (quantity_after>=0),
 reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 400),
 actor_id uuid NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 UNIQUE (tenant_id,company_id,request_id),
 FOREIGN KEY (tenant_id,company_id,lot_id) REFERENCES public.inventory_lots(tenant_id,company_id,id),
 CHECK (quantity_before+delta=quantity_after AND delta<>0),
 CHECK (kind='adjustment' OR (kind='receipt' AND delta>0) OR (kind='shipment' AND delta<0))
);
CREATE INDEX wls_stock_movements_lot_idx ON private.wls_stock_movements(tenant_id,company_id,lot_id,recorded_at);
ALTER TABLE private.wls_stock_movements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.wls_stock_movements FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER wls_stock_movements_immutable BEFORE UPDATE OR DELETE ON private.wls_stock_movements
 FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();

CREATE FUNCTION private.wls_apply_stock_movement(
 p_tenant uuid, p_company uuid, p_lot uuid, p_request uuid, p_actor uuid,
 p_kind text, p_unit text, p_delta numeric, p_reason text
) RETURNS private.wls_stock_movements
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE
 prior private.wls_stock_movements;
 lot public.inventory_lots;
 resulting_qty numeric;
BEGIN
 IF p_tenant IS NULL OR p_company IS NULL OR p_lot IS NULL OR p_request IS NULL OR p_actor IS NULL
    OR p_kind IS NULL OR p_kind NOT IN ('receipt','shipment','adjustment')
    OR nullif(btrim(p_unit),'') IS NULL OR p_delta IS NULL
    OR p_delta NOT BETWEEN -99999999999.999 AND 99999999999.999
    OR p_delta=0 OR p_delta<>trunc(p_delta,3)
    OR (p_kind='receipt' AND p_delta<0) OR (p_kind='shipment' AND p_delta>0)
    OR coalesce(length(btrim(p_reason)),0) NOT BETWEEN 1 AND 400
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='invalid_stock_movement'; END IF;

 -- Order the request lock before the lot lock. A retry with a different lot
 -- is a conflict even if no row lock would be shared by the two requests.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text||':'||p_company::text||':'||p_request::text,21101));
 SELECT * INTO prior FROM private.wls_stock_movements
 WHERE tenant_id=p_tenant AND company_id=p_company AND request_id=p_request;
 IF FOUND THEN
  IF ROW(prior.lot_id,prior.actor_id,prior.kind,prior.unit,prior.delta,prior.reason)
   IS DISTINCT FROM ROW(p_lot,p_actor,p_kind,p_unit,p_delta,btrim(p_reason))
  THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='stock_request_conflict'; END IF;
  RETURN prior;
 END IF;

 SELECT * INTO lot FROM public.inventory_lots
 WHERE id=p_lot AND tenant_id=p_tenant AND company_id=p_company AND company_classification_status='resolved'
 FOR UPDATE;
 IF NOT FOUND OR lot.unit IS DISTINCT FROM p_unit
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='stock_lot_scope_or_unit'; END IF;
 IF lot.status='blocked'
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='stock_lot_blocked'; END IF;

 resulting_qty := lot.qty_on_hand+p_delta;
 IF resulting_qty<lot.qty_reserved OR resulting_qty>99999999999.999
 THEN RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='stock_quantity_out_of_range'; END IF;

 UPDATE public.inventory_lots
 SET qty_on_hand=resulting_qty,
     status=CASE WHEN resulting_qty=0 THEN 'depleted' ELSE 'available' END
 WHERE id=p_lot;
 INSERT INTO private.wls_stock_movements
  (tenant_id,company_id,lot_id,request_id,kind,unit,delta,quantity_before,quantity_after,reason,actor_id)
 VALUES (p_tenant,p_company,p_lot,p_request,p_kind,p_unit,p_delta,lot.qty_on_hand,resulting_qty,btrim(p_reason),p_actor)
 RETURNING * INTO prior;
 RETURN prior;
END $$;

REVOKE ALL ON FUNCTION private.wls_apply_stock_movement(uuid,uuid,uuid,uuid,uuid,text,text,numeric,text)
 FROM PUBLIC,anon,authenticated,service_role;

-- Read the operational stock DTO using the existing explicit inventory grant.
-- The legacy route stays closed while write and customs workflows are adopted.
GRANT SELECT (sku,warehouse,lot_code,qty_on_hand,qty_reserved,unit,status)
 ON public.inventory_lots TO rotero_delivery_scope_owner;

CREATE FUNCTION public.rpc_wls_inventory_lots(
 p_tenant_id uuid, p_company_id uuid, p_search text DEFAULT '', p_limit integer DEFAULT 50, p_offset integer DEFAULT 0
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
 search_term text:=lower(btrim(coalesce(p_search,'')));
BEGIN
 IF p_tenant_id IS NULL OR p_company_id IS NULL
    OR NOT private.multi05_has_company_capability(p_tenant_id,p_company_id,'inventory.read')
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 IF length(search_term)>100 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 200
    OR p_offset IS NULL OR p_offset<0
 THEN RETURN jsonb_build_object('error','invalid_filters'); END IF;

 RETURN (
  WITH matching AS MATERIALIZED (
   SELECT id,sku,warehouse,lot_code,qty_on_hand,qty_reserved,unit,status
   FROM public.inventory_lots
   WHERE tenant_id=p_tenant_id AND company_id=p_company_id AND company_classification_status='resolved'
    AND (search_term='' OR strpos(lower(sku),search_term)>0 OR strpos(lower(coalesce(lot_code,'')),search_term)>0)
  ), page AS (
   SELECT * FROM matching ORDER BY sku,id LIMIT p_limit OFFSET p_offset
  )
  SELECT jsonb_build_object(
   'total',(SELECT count(*) FROM matching),
   'rows',coalesce((SELECT jsonb_agg(to_jsonb(page) ORDER BY sku,id) FROM page),'[]'::jsonb)
  )
 );
END $$;
REVOKE ALL ON FUNCTION public.rpc_wls_inventory_lots(uuid,uuid,text,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_wls_inventory_lots(uuid,uuid,text,integer,integer) TO authenticated;
DO $$
DECLARE
 can_create boolean:=has_schema_privilege('rotero_delivery_scope_owner','public','CREATE');
BEGIN
 IF NOT can_create THEN GRANT CREATE ON SCHEMA public TO rotero_delivery_scope_owner; END IF;
 ALTER FUNCTION public.rpc_wls_inventory_lots(uuid,uuid,text,integer,integer) OWNER TO rotero_delivery_scope_owner;
 IF NOT can_create THEN REVOKE CREATE ON SCHEMA public FROM rotero_delivery_scope_owner; END IF;
END $$;

COMMIT;
