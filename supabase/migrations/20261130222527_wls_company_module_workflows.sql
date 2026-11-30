-- Operational workflows for the company cutover. Historic rows stay unassigned.
BEGIN;

SET LOCAL ROLE rotero_company_access_owner;
DO $$
DECLARE previous_check text;
BEGIN
 SELECT pg_get_expr(conbin,conrelid) INTO STRICT previous_check FROM pg_constraint
 WHERE conrelid='public.membership_company_capabilities'::regclass
   AND conname='membership_company_capabilities_capability_code_check';
 ALTER TABLE public.membership_company_capabilities DROP CONSTRAINT membership_company_capabilities_capability_code_check;
 EXECUTE format('ALTER TABLE public.membership_company_capabilities ADD CONSTRAINT membership_company_capabilities_capability_code_check CHECK ((%s) OR capability_code IN (''pipeline.write'',''pipeline.approve'',''claims.read'',''claims.write'',''inventory.write'',''customs.write''))',previous_check);
END $$;
SET LOCAL ROLE postgres;

DO $$
DECLARE definition text; marker text:='''pipeline.read'',''inventory.read''';
BEGIN
 SELECT pg_get_functiondef('public.rpc_delivery_context(uuid)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,marker)=0 THEN RAISE EXCEPTION 'unreviewed company context'; END IF;
 EXECUTE replace(definition,marker,marker||',''pipeline.write'',''pipeline.approve'',''claims.read'',''claims.write'',''inventory.write'',''customs.read'',''customs.write''');
END $$;

CREATE TABLE private.wls_module_commands(
 tenant_id uuid NOT NULL, company_id uuid NOT NULL, request_id uuid NOT NULL, actor_id uuid NOT NULL,
 fingerprint text NOT NULL, response jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 PRIMARY KEY(tenant_id,company_id,request_id)
);
CREATE TABLE private.wls_customs_shipments(
 movement_id uuid PRIMARY KEY REFERENCES private.wls_stock_movements(id),
 descargo_id uuid NOT NULL UNIQUE REFERENCES public.customs_descargo_lines(id),
 actor_id uuid NOT NULL, recorded_at timestamptz NOT NULL DEFAULT statement_timestamp()
);
ALTER TABLE private.wls_module_commands ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_customs_shipments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.wls_module_commands,private.wls_customs_shipments FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER wls_module_commands_immutable BEFORE UPDATE OR DELETE ON private.wls_module_commands
 FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();
CREATE TRIGGER wls_customs_shipments_immutable BEFORE UPDATE OR DELETE ON private.wls_customs_shipments
 FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();

CREATE FUNCTION private.wls_module_read_cap(p_module text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT CASE p_module
 WHEN 'commercial' THEN 'pipeline.read' WHEN 'claims' THEN 'claims.read'
 WHEN 'inventory' THEN 'inventory.read' WHEN 'customs' THEN 'customs.read' END
$$;

CREATE FUNCTION public.rpc_wls_module_list(p_tenant_id uuid,p_company_id uuid,p_module text,p_query text DEFAULT '',
 p_offset integer DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
 cap text:=private.wls_module_read_cap(p_module);
 search text:=lower(btrim(coalesce(p_query,'')));
 rows jsonb; shipments jsonb:='[]'::jsonb;
 choices jsonb:='[]'::jsonb;
BEGIN
 IF cap IS NULL OR NOT private.delivery_required(p_tenant_id)
  OR NOT private.multi05_has_company_capability(p_tenant_id,p_company_id,cap)
  OR NOT public.tanda1_user_has_role(p_tenant_id,
   CASE WHEN p_module IN ('commercial','claims') THEN ARRAY['admin'] ELSE ARRAY['admin','operator'] END)
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 IF search IS NULL OR length(search)>100 OR p_offset IS NULL OR p_offset<0 THEN
  RETURN jsonb_build_object('error','invalid_filters');
 END IF;
 IF p_module='inventory' THEN
  RETURN public.rpc_wls_inventory_lots(p_tenant_id,p_company_id,search,50,p_offset);
 END IF;
 SELECT coalesce(jsonb_agg(d.item ORDER BY d.label,d.id),'[]'::jsonb) INTO rows FROM (
  SELECT s.id,s.label,s.item FROM (
   SELECT q.id,q.title AS label,jsonb_build_object('id',q.id,'label',q.title,'status',q.quote_status,'reference',q.quote_reference,
     'operation_id',CASE WHEN private.delivery_root_company(p_tenant_id,'operation',q.converted_operation_id)=p_company_id
      THEN q.converted_operation_id END)
    || CASE WHEN private.multi05_has_company_capability(p_tenant_id,p_company_id,'financial.full.read')
       THEN jsonb_build_object('price',q.value,'currency',q.currency) ELSE '{}'::jsonb END AS item
   FROM public.crm_deals q WHERE p_module='commercial' AND q.tenant_id=p_tenant_id
    AND q.company_id=p_company_id AND q.company_classification_status='resolved'
   UNION ALL
   SELECT c.id,c.subject,jsonb_build_object('id',c.id,'label',c.subject,'reference',c.claim_number,
    'status',c.status,'operation_id',c.operation_id,'description',c.description)
   FROM public.service_claims c WHERE p_module='claims' AND c.tenant_id=p_tenant_id AND c.operation_id IS NOT NULL
    AND private.delivery_root_company(p_tenant_id,'operation',c.operation_id)=p_company_id
   UNION ALL
   SELECT p.id,p.pedimento_number,jsonb_build_object('id',p.id,'label',p.pedimento_number,'operation_id',p.operation_id,'status',p.status)
   FROM public.customs_pedimentos p WHERE p_module='customs' AND p.tenant_id=p_tenant_id AND p.operation_id IS NOT NULL
    AND private.delivery_root_company(p_tenant_id,'operation',p.operation_id)=p_company_id
  ) s WHERE strpos(lower(s.label),search)>0 OR search=''
  ORDER BY s.label,s.id LIMIT 51 OFFSET p_offset
 ) d;

 IF p_module IN ('claims','customs') THEN
  SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.label,o.id),'[]'::jsonb) INTO choices FROM (
   SELECT id,reference_code AS label FROM public.operations
   WHERE tenant_id=p_tenant_id AND company_id=p_company_id AND company_classification_status='resolved'
   ORDER BY reference_code,id LIMIT 200
  ) o;
 ELSIF p_module='commercial' THEN
  SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.label,c.id),'[]'::jsonb) INTO choices FROM (
   SELECT id,display_name AS label FROM public.customers WHERE tenant_id=p_tenant_id
   ORDER BY display_name,id LIMIT 200
  ) c;
 END IF;
 IF p_module='customs' THEN
  SELECT coalesce(jsonb_agg(to_jsonb(s) ORDER BY s.label,s.id),'[]'::jsonb) INTO shipments FROM (
   SELECT m.id,concat(l.sku,' · ',coalesce(l.lot_code,'—'),' · ',-m.delta,' ',m.unit) AS label
   FROM private.wls_stock_movements m JOIN public.inventory_lots l
    ON (l.tenant_id,l.company_id,l.id)=(m.tenant_id,m.company_id,m.lot_id)
   WHERE m.tenant_id=p_tenant_id AND m.company_id=p_company_id AND m.kind='shipment'
     AND l.company_classification_status='resolved'
     AND NOT EXISTS(SELECT FROM private.wls_customs_shipments x WHERE x.movement_id=m.id)
   ORDER BY m.recorded_at DESC,m.id LIMIT 200
  ) s;
 END IF;
 RETURN jsonb_build_object('rows',rows-50,'has_more',jsonb_array_length(rows)>50,'choices',choices,'shipments',shipments);
END $$;

CREATE FUNCTION public.rpc_wls_module_action(p_tenant_id uuid,p_company_id uuid,p_module text,p_action text,
 p_record_id uuid,p_request_id uuid,p_payload jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
 actor uuid:=auth.uid(); cap text; fingerprint text; receipt private.wls_module_commands;
 result jsonb; target uuid; parent_id uuid; evidence_id uuid; label text; price numeric;
 deal public.crm_deals; stock private.wls_stock_movements; lot public.inventory_lots;
 ped public.customs_pedimentos; next_sequence integer;
BEGIN
 cap:=CASE p_module
  WHEN 'commercial' THEN CASE WHEN p_action IN ('approve','reject') THEN 'pipeline.approve' ELSE 'pipeline.write' END
  WHEN 'claims' THEN 'claims.write' WHEN 'inventory' THEN 'inventory.write' WHEN 'customs' THEN 'customs.write' END;
 IF actor IS NULL OR p_request_id IS NULL OR cap IS NULL OR NOT private.delivery_required(p_tenant_id)
  OR NOT private.multi05_has_company_capability(p_tenant_id,p_company_id,private.wls_module_read_cap(p_module))
  OR NOT private.multi05_has_company_capability(p_tenant_id,p_company_id,cap)
  OR NOT public.tanda1_user_has_role(p_tenant_id,
   CASE WHEN p_module IN ('commercial','claims') THEN ARRAY['admin'] ELSE ARRAY['admin','operator'] END)
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
 IF p_action IS NULL OR p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR length(p_payload::text)>24000 THEN
  RETURN jsonb_build_object('error','invalid_payload');
 END IF;
 IF p_module='commercial' AND p_action='convert'
   AND NOT private.multi05_has_company_capability(p_tenant_id,p_company_id,'operations.capture')
 THEN RETURN jsonb_build_object('error','unauthorized'); END IF;

 fingerprint:=encode(sha256(convert_to(jsonb_build_array(p_module,p_action,p_record_id,p_payload)::text,'UTF8')),'hex');
 PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant_id::text||':'||p_company_id::text||':'||p_request_id::text,21102));
 SELECT * INTO receipt FROM private.wls_module_commands
 WHERE tenant_id=p_tenant_id AND company_id=p_company_id AND request_id=p_request_id;
 IF FOUND THEN
  IF receipt.actor_id IS DISTINCT FROM actor OR receipt.fingerprint IS DISTINCT FROM fingerprint THEN
   RETURN jsonb_build_object('error','request_conflict');
  END IF;
  RETURN receipt.response;
 END IF;

 label:=nullif(btrim(p_payload->>'label'),'');
 IF p_module='commercial' THEN
  IF p_action='create' AND p_record_id IS NULL THEN
   parent_id:=(p_payload->>'customer_id')::uuid;
   IF label IS NULL OR length(label)>180 OR NOT EXISTS (
    SELECT FROM public.customers c WHERE c.id=parent_id AND c.tenant_id=p_tenant_id
   ) THEN RETURN jsonb_build_object('error','invalid_customer_or_label'); END IF;
   price:=nullif(p_payload->>'price','')::numeric;
   IF price IS NOT NULL THEN
    IF NOT (private.multi05_has_company_capability(p_tenant_id,p_company_id,'financial.full.read')
         AND private.multi05_has_company_capability(p_tenant_id,p_company_id,'finance.write'))
    THEN RETURN jsonb_build_object('error','financial_authorization_required'); END IF;
    IF price<0 OR price>999999999999.99 OR price<>trunc(price,2) OR coalesce(p_payload->>'currency','') NOT IN ('MXN','USD')
    THEN RETURN jsonb_build_object('error','invalid_quote_fields'); END IF;
   END IF;
   INSERT INTO public.crm_deals(tenant_id,customer_id,title,company,quote_reference,owner_user_id,value,currency,quote_payload)
   SELECT p_tenant_id,c.id,label,c.display_name,'COT-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,16)),actor,
    price,CASE WHEN price IS NULL THEN 'MXN' ELSE p_payload->>'currency' END,
    jsonb_build_object(
     'service_type',nullif(btrim(p_payload->>'service_type'),''),
     'origin_place',jsonb_build_object('municipality',p_payload->>'origin','state',p_payload->>'origin_state','countryCode',p_payload->>'origin_country'),
     'destination_place',jsonb_build_object('municipality',p_payload->>'destination','state',p_payload->>'destination_state','countryCode',p_payload->>'destination_country'),
     'operational_window_start',(p_payload->>'window_start')::timestamptz,
     'operational_window_end',(p_payload->>'window_end')::timestamptz,
     'cargo_summary',jsonb_build_object('description',p_payload->>'cargo')
    ) FROM public.customers c WHERE c.id=parent_id AND c.tenant_id=p_tenant_id RETURNING * INTO deal;
   IF coalesce(length(btrim(p_payload->>'cargo')),0) NOT BETWEEN 1 AND 400
     OR coalesce(p_payload->>'origin_country','') NOT IN ('MX','US')
     OR coalesce(p_payload->>'destination_country','') NOT IN ('MX','US')
     OR NOT coalesce(public.crm_quote_ready_for_approval(deal.quote_payload),false)
   THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='invalid_quote_fields'; END IF;
   INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
   VALUES(p_tenant_id,'crm_deals',deal.id,p_company_id,'company quote capture',actor) RETURNING id INTO evidence_id;
   UPDATE public.crm_deals SET company_id=p_company_id,company_classification_status='resolved',company_classification_event_id=evidence_id WHERE id=deal.id;
   result:=jsonb_build_object('id',deal.id);
  ELSE
   SELECT * INTO deal FROM public.crm_deals WHERE id=p_record_id AND tenant_id=p_tenant_id
    AND company_id=p_company_id AND company_classification_status='resolved' FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;
   CASE p_action
    WHEN 'price' THEN
     IF deal.quote_status<>'draft' THEN RETURN jsonb_build_object('error','invalid_quote_status'); END IF;
     IF NOT (private.multi05_has_company_capability(p_tenant_id,p_company_id,'financial.full.read')
          AND private.multi05_has_company_capability(p_tenant_id,p_company_id,'finance.write'))
     THEN RETURN jsonb_build_object('error','financial_authorization_required'); END IF;
     price:=nullif(p_payload->>'price','')::numeric;
     IF price IS NULL OR price<0 OR price>999999999999.99 OR price<>trunc(price,2)
       OR coalesce(p_payload->>'currency','') NOT IN ('MXN','USD')
     THEN RETURN jsonb_build_object('error','invalid_quote_fields'); END IF;
     UPDATE public.crm_deals SET value=price,currency=p_payload->>'currency' WHERE id=deal.id;
     result:=jsonb_build_object('id',deal.id);
    WHEN 'submit' THEN result:=private.delivery_core_5419addff5df84ddcc19(deal.id);
    WHEN 'approve' THEN result:=private.delivery_core_5b3b70c72577d93537bf(deal.id,p_payload->>'reason');
    WHEN 'reject' THEN result:=private.delivery_core_dbc2183c13f57ce4882e(deal.id,p_payload->>'reason');
    WHEN 'convert' THEN
     IF deal.converted_operation_id IS NOT NULL AND
       private.delivery_root_company(p_tenant_id,'operation',deal.converted_operation_id) IS DISTINCT FROM p_company_id
     THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;
     IF (deal.value IS NOT NULL OR deal.quote_payload ?| ARRAY['customer_price_amount','provider_cost_amount'])
      AND NOT (private.multi05_has_company_capability(p_tenant_id,p_company_id,'financial.full.read')
           AND private.multi05_has_company_capability(p_tenant_id,p_company_id,'finance.write'))
     THEN RETURN jsonb_build_object('error','financial_authorization_required'); END IF;
     result:=private.delivery_core_5cdc4c99fa598ba99923(deal.id,p_payload->>'reason');
     IF result->>'error' IS NULL AND deal.converted_operation_id IS NULL THEN
      target:=(result->>'operation_id')::uuid;
      INSERT INTO private.operation_company_classification_events(tenant_id,operation_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
      VALUES(p_tenant_id,target,p_company_id,'resolved','verified_source_record','company quote conversion '||deal.id,actor)
      RETURNING id INTO evidence_id;
      UPDATE public.operations SET company_id=p_company_id,company_classification_status='resolved',company_classification_event_id=evidence_id
      WHERE id=target AND tenant_id=p_tenant_id;
     END IF;
    ELSE RETURN jsonb_build_object('error','invalid_action');
   END CASE;
  END IF;
 ELSIF p_module='claims' THEN
  IF p_action='create' AND p_record_id IS NULL THEN
   parent_id:=(p_payload->>'operation_id')::uuid;
   IF private.delivery_root_company(p_tenant_id,'operation',parent_id) IS DISTINCT FROM p_company_id
   THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;
   result:=private.delivery_core_c190d142fddf66c2806f(p_tenant_id,jsonb_build_object(
    'operation_id',parent_id,'subject',label,'description',p_payload->>'description',
    'claim_type',p_payload->>'claim_type','priority',p_payload->>'priority'));
  ELSIF p_action='transition' THEN
   SELECT operation_id INTO parent_id FROM public.service_claims WHERE id=p_record_id AND tenant_id=p_tenant_id FOR UPDATE;
   IF NOT FOUND OR private.delivery_root_company(p_tenant_id,'operation',parent_id) IS DISTINCT FROM p_company_id
   THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;
   result:=private.delivery_core_6d6fa3bb0c64ff048a71(p_record_id,p_payload->>'status',p_payload->>'reason');
  ELSE RETURN jsonb_build_object('error','invalid_action');
  END IF;
 ELSIF p_module='inventory' THEN
  IF p_action='create' AND p_record_id IS NULL THEN
   IF label IS NULL OR length(label)>100 OR coalesce(length(btrim(p_payload->>'unit')),0) NOT BETWEEN 1 AND 35
    OR coalesce(length(btrim(p_payload->>'warehouse')),0)>120 OR coalesce(length(btrim(p_payload->>'lot_code')),0)>100
   THEN RETURN jsonb_build_object('error','invalid_inventory_fields'); END IF;
   INSERT INTO public.inventory_lots(tenant_id,sku,unit,warehouse,lot_code,status)
   VALUES(p_tenant_id,label,btrim(p_payload->>'unit'),nullif(btrim(p_payload->>'warehouse'),''),
    nullif(btrim(p_payload->>'lot_code'),''),'depleted') RETURNING id INTO target;
   INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
   VALUES(p_tenant_id,'inventory_lots',target,p_company_id,'company lot capture',actor) RETURNING id INTO evidence_id;
   UPDATE public.inventory_lots SET company_id=p_company_id,company_classification_status='resolved',company_classification_event_id=evidence_id WHERE id=target;
   result:=jsonb_build_object('id',target);
  ELSIF p_action='move' THEN
   stock:=private.wls_apply_stock_movement(p_tenant_id,p_company_id,p_record_id,p_request_id,actor,
    p_payload->>'kind',p_payload->>'unit',(p_payload->>'delta')::numeric,p_payload->>'reason');
   result:=jsonb_build_object('id',stock.id,'quantity_before',stock.quantity_before,'quantity_after',stock.quantity_after);
  ELSIF p_action IN ('block_lot','unblock_lot') THEN
   IF coalesce(length(btrim(p_payload->>'reason')),0) NOT BETWEEN 1 AND 400
   THEN RETURN jsonb_build_object('error','reason_required'); END IF;
   SELECT * INTO lot FROM public.inventory_lots WHERE id=p_record_id AND tenant_id=p_tenant_id
    AND company_id=p_company_id AND company_classification_status='resolved' FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;
   IF (p_action='block_lot')=(lot.status='blocked') THEN RETURN jsonb_build_object('error','lot_status_conflict'); END IF;
   UPDATE public.inventory_lots SET status=CASE WHEN p_action='block_lot' THEN 'blocked'
     WHEN lot.qty_on_hand=0 THEN 'depleted' ELSE 'available' END
   WHERE id=lot.id RETURNING status INTO label;
   result:=jsonb_build_object('id',lot.id,'status',label);
  ELSE RETURN jsonb_build_object('error','invalid_action');
  END IF;
 ELSE
  IF p_action='create' AND p_record_id IS NULL THEN
   parent_id:=(p_payload->>'operation_id')::uuid;
   IF private.delivery_root_company(p_tenant_id,'operation',parent_id) IS DISTINCT FROM p_company_id
   THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;
   IF label IS NULL OR length(label)>40 OR coalesce(length(btrim(p_payload->>'regimen')),0)>120
     OR coalesce(length(btrim(p_payload->>'aduana')),0)>120
   THEN RETURN jsonb_build_object('error','invalid_customs_fields'); END IF;
   INSERT INTO public.customs_pedimentos(tenant_id,operation_id,pedimento_number,aduana,regimen)
   VALUES(p_tenant_id,parent_id,label,nullif(btrim(p_payload->>'aduana'),''),nullif(btrim(p_payload->>'regimen'),''))
   RETURNING id INTO target;
   result:=jsonb_build_object('id',target);
  ELSIF p_action IN ('discharge','close_record') THEN
   SELECT * INTO ped FROM public.customs_pedimentos WHERE id=p_record_id AND tenant_id=p_tenant_id FOR UPDATE;
   IF NOT FOUND OR private.delivery_root_company(p_tenant_id,'operation',ped.operation_id) IS DISTINCT FROM p_company_id
   THEN RETURN jsonb_build_object('error','not_found_or_unauthorized'); END IF;
   IF ped.status IN ('closed','blocked') THEN RETURN jsonb_build_object('error','customs_status_conflict'); END IF;
   IF p_action='close_record' THEN
    IF coalesce(length(btrim(p_payload->>'reason')),0) NOT BETWEEN 1 AND 400
    THEN RETURN jsonb_build_object('error','reason_required'); END IF;
    IF NOT EXISTS(SELECT FROM public.customs_descargo_lines WHERE pedimento_id=ped.id)
      OR EXISTS(SELECT FROM public.customs_descargo_lines l
       WHERE l.pedimento_id=ped.id AND NOT EXISTS(SELECT FROM private.wls_customs_shipments m WHERE m.descargo_id=l.id))
      OR public.rpc_wls_customs_pedimento(p_tenant_id,p_company_id,ped.id)?'error'
    THEN RETURN jsonb_build_object('error','customs_classification_pending'); END IF;
    UPDATE public.customs_pedimentos SET status='closed' WHERE id=ped.id;
    result:=jsonb_build_object('id',ped.id,'status','closed');
   ELSE
   SELECT * INTO stock FROM private.wls_stock_movements
   WHERE id=(p_payload->>'movement_id')::uuid AND tenant_id=p_tenant_id AND company_id=p_company_id AND kind='shipment'
   FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('error','invalid_shipment'); END IF;
   IF EXISTS(SELECT FROM private.wls_customs_shipments WHERE movement_id=stock.id)
   THEN RETURN jsonb_build_object('error','shipment_already_linked'); END IF;
   SELECT * INTO lot FROM public.inventory_lots WHERE id=stock.lot_id
    AND tenant_id=p_tenant_id AND company_id=p_company_id AND company_classification_status='resolved';
   IF NOT FOUND OR lot.unit IS DISTINCT FROM stock.unit THEN RETURN jsonb_build_object('error','invalid_shipment'); END IF;
   SELECT coalesce(max(l.sequence_no),0)+1 INTO next_sequence FROM public.customs_descargo_lines l WHERE l.pedimento_id=ped.id;
   INSERT INTO public.customs_descargo_lines(tenant_id,pedimento_id,sequence_no,sku,lot_code,qty,unit,inventory_lot_id)
   VALUES(p_tenant_id,ped.id,next_sequence,lot.sku,lot.lot_code,-stock.delta,stock.unit,lot.id) RETURNING id INTO target;
   INSERT INTO private.wls_customs_shipments(movement_id,descargo_id,actor_id) VALUES(stock.id,target,actor);
   result:=jsonb_build_object('id',target,'quantity',-stock.delta);
   END IF;
  ELSE RETURN jsonb_build_object('error','invalid_action');
  END IF;
 END IF;
 IF result IS NULL OR result->>'error' IS NOT NULL THEN
  RETURN coalesce(result,jsonb_build_object('error','workflow_failed'));
 END IF;
 INSERT INTO private.wls_module_commands(tenant_id,company_id,request_id,actor_id,fingerprint,response)
 VALUES(p_tenant_id,p_company_id,p_request_id,actor,fingerprint,result);
 INSERT INTO public.audit_log(tenant_id,actor_user_id,action,entity_type,entity_id,metadata)
 VALUES(p_tenant_id,actor,'company_'||p_module||'_'||p_action,p_module,
  coalesce(p_record_id,(result->>'id')::uuid),
  jsonb_build_object('company_id',p_company_id,'request_id',p_request_id)
   || CASE WHEN p_action IN ('block_lot','unblock_lot','close_record')
     THEN jsonb_build_object('reason',btrim(p_payload->>'reason')) ELSE '{}'::jsonb END);
 RETURN result;
EXCEPTION
 WHEN invalid_parameter_value OR invalid_text_representation OR datetime_field_overflow OR numeric_value_out_of_range OR check_violation
   OR foreign_key_violation OR not_null_violation THEN RETURN jsonb_build_object('error','invalid_module_data');
 WHEN unique_violation THEN RETURN jsonb_build_object('error','duplicate_reference');
END $$;

REVOKE ALL ON FUNCTION private.wls_module_read_cap(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.rpc_wls_module_list(uuid,uuid,text,text,integer),
 public.rpc_wls_module_action(uuid,uuid,text,text,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_wls_module_list(uuid,uuid,text,text,integer),
 public.rpc_wls_module_action(uuid,uuid,text,text,uuid,uuid,jsonb) TO authenticated;
COMMIT;
