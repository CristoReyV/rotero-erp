-- Run only against a disposable database. All fixture data rolls back.
\set ON_ERROR_STOP on
BEGIN;
CREATE FUNCTION pg_temp.assert_true(value boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 IF value IS DISTINCT FROM true THEN RAISE EXCEPTION 'assertion failed: %',label; END IF;
END $$;
CREATE FUNCTION pg_temp.reject(statement text, expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
  EXECUTE statement;
 EXCEPTION WHEN invalid_parameter_value THEN
  IF SQLERRM=expected THEN RETURN; END IF;
  RAISE;
 END;
 RAISE EXCEPTION 'expected rejection: %',expected;
END $$;

SET LOCAL ROLE rotero_company_access_owner;
GRANT INSERT,SELECT ON public.companies,
 public.membership_company_access,public.membership_company_capabilities TO postgres;
SET LOCAL ROLE rotero_operations_read_owner;
GRANT INSERT,SELECT ON private.operation_company_classification_events TO postgres;
RESET ROLE;
DO $fixtures$
DECLARE
 t uuid; a uuid; b uuid; actor uuid:=gen_random_uuid(); other_actor uuid:=gen_random_uuid();
 l uuid; other_lot uuid; c uuid; d uuid; event uuid; name text; target uuid;
 operation_a uuid; operation_b uuid; pedimento_a uuid; pedimento_b uuid; pedimento_pending uuid;
BEGIN
 INSERT INTO public.tenants(name,slug) VALUES('WLS V2.1 fixtures','wls-v21-local-'||gen_random_uuid()) RETURNING id INTO t;
 INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
 VALUES(t,'Fixture A','Fixture A','AAA010101ZZ1','active') RETURNING id INTO a;
 INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
 VALUES(t,'Fixture B','Fixture B','BBB010101BB2','active') RETURNING id INTO b;
 INSERT INTO auth.users(id,email) VALUES(actor,actor||'@example.test'),(other_actor,other_actor||'@example.test');
 INSERT INTO public.memberships(tenant_id,user_id,role) VALUES(t,actor,'operator'),(t,other_actor,'finance');
 INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by)
 VALUES(t,actor,a,actor),(t,other_actor,a,actor);
 INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,approval_reference,granted_by)
 VALUES(t,actor,a,'inventory.read','synthetic test authorization',actor),(t,actor,a,'customs.read','synthetic test authorization',actor);

 INSERT INTO public.inventory_lots(tenant_id,sku,unit,qty_reserved,unit_cost)
 VALUES(t,'DEMO-SKU','Piezas',3,900) RETURNING id INTO l;
 INSERT INTO public.inventory_lots(tenant_id,sku) VALUES(t,'DEMO-SKU-OTHER') RETURNING id INTO other_lot;
 INSERT INTO public.inventory_lots(tenant_id,sku) VALUES(t,'DEMO-SKU-PENDING');
 INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
 VALUES(t,'inventory_lots',other_lot,b,'synthetic test classification',actor) RETURNING id INTO event;
 UPDATE public.inventory_lots SET company_id=b,company_classification_event_id=event,company_classification_status='resolved'
 WHERE id=other_lot;
 INSERT INTO public.operations(tenant_id,reference_code) VALUES(t,'V21-A') RETURNING id INTO operation_a;
 INSERT INTO public.operations(tenant_id,reference_code) VALUES(t,'V21-B') RETURNING id INTO operation_b;
 FOR target,name IN SELECT * FROM (VALUES (operation_a,a::text),(operation_b,b::text)) AS fixture(id,company)
 LOOP
  INSERT INTO private.operation_company_classification_events(tenant_id,operation_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
  VALUES(t,target,name::uuid,'resolved','verified_source_record','synthetic test classification',actor) RETURNING id INTO event;
  UPDATE public.operations SET company_id=name::uuid,company_classification_event_id=event,company_classification_status='resolved'
  WHERE id=target;
 END LOOP;
 INSERT INTO public.customs_pedimentos(tenant_id,pedimento_number,operation_id,total_value)
 VALUES(t,'SYNTHETIC-A',operation_a,500) RETURNING id INTO pedimento_a;
 INSERT INTO public.customs_pedimentos(tenant_id,pedimento_number,operation_id)
 VALUES(t,'SYNTHETIC-B',operation_b) RETURNING id INTO pedimento_b;
 INSERT INTO public.customs_pedimentos(tenant_id,pedimento_number,operation_id)
 VALUES(t,'SYNTHETIC-REVIEW',operation_a) RETURNING id INTO pedimento_pending;
 INSERT INTO public.customs_descargo_lines(tenant_id,pedimento_id,sequence_no,sku,qty,inventory_lot_id)
 VALUES(t,pedimento_a,1,'DEMO-SKU',2,l),(t,pedimento_pending,1,'DEMO-SKU-OTHER',1,other_lot);
 INSERT INTO public.billing_cfdis(tenant_id,rfc_emisor,rfc_receptor,has_complemento_pago)
 VALUES(t,'AAA010101ZZ1','BBB010101BB2',true) RETURNING id INTO c;
 INSERT INTO public.billing_cfdis(tenant_id,rfc_emisor,rfc_receptor,has_complemento_pago)
 VALUES(t,'AAA010101ZZ1','BBB010101BB2',true) RETURNING id INTO d;
 FOR name,target IN SELECT * FROM (VALUES ('inventory_lots',l),('billing_cfdis',c),('billing_cfdis',d)) AS fixtures(kind,id)
 LOOP
  INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
  VALUES(t,name,target,a,'synthetic test classification',actor) RETURNING id INTO event;
  EXECUTE format('UPDATE public.%I SET company_id=$1,company_classification_event_id=$2,company_classification_status=$3 WHERE id=$4',name)
    USING a,event,'resolved',target;
 END LOOP;
 INSERT INTO private.wls_pmt_series(tenant_id,company_id,issuer_rfc,serie,next_folio,approval_reference)
 VALUES(t,a,'AAA010101ZZ1','PMT',70,'synthetic reconciled opening sequence');
 PERFORM set_config('wls.v21_tenant',t::text,true);
 PERFORM set_config('wls.v21_company',a::text,true);
 PERFORM set_config('wls.v21_other',b::text,true);
 PERFORM set_config('wls.v21_actor',actor::text,true);
 PERFORM set_config('wls.v21_other_actor',other_actor::text,true);
 PERFORM set_config('wls.v21_lot',l::text,true);
 PERFORM set_config('wls.v21_first',c::text,true);
 PERFORM set_config('wls.v21_second',d::text,true);
 PERFORM set_config('wls.v21_pedimento_a',pedimento_a::text,true);
 PERFORM set_config('wls.v21_pedimento_b',pedimento_b::text,true);
 PERFORM set_config('wls.v21_pedimento_pending',pedimento_pending::text,true);
END $fixtures$;
CREATE FUNCTION pg_temp.id(name text) RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT current_setting('wls.v21_'||name)::uuid
$$;
CREATE FUNCTION pg_temp.move(request_id uuid, kind text, delta numeric, company_key text DEFAULT 'company', unit text DEFAULT 'Piezas')
RETURNS private.wls_stock_movements LANGUAGE sql AS $$
 SELECT private.wls_apply_stock_movement(pg_temp.id('tenant'),pg_temp.id(company_key),pg_temp.id('lot'),request_id,
  pg_temp.id('actor'),kind,unit,delta,'synthetic adjustment')
$$;
CREATE FUNCTION pg_temp.reserve(draft_key text, request_id uuid, request_sha text DEFAULT repeat('a',64),
 series text DEFAULT 'PMT', company_key text DEFAULT 'company')
RETURNS private.wls_pmt_reservations LANGUAGE sql AS $$
 SELECT private.wls_reserve_pmt_folio(pg_temp.id('tenant'),pg_temp.id(company_key),pg_temp.id(draft_key),
  request_id,series,request_sha)
$$;

SELECT pg_temp.assert_true((pg_temp.move('00000000-0000-4000-8000-000000000001','receipt',14)).quantity_after=14,'receipt');
SELECT pg_temp.assert_true((pg_temp.move('00000000-0000-4000-8000-000000000002','shipment',-6)).quantity_after=8,'partial shipment');
SELECT pg_temp.assert_true((pg_temp.move('00000000-0000-4000-8000-000000000001','receipt',14)).quantity_after=14,'frozen retry result');
SELECT pg_temp.reject($q$SELECT pg_temp.move('00000000-0000-4000-8000-000000000001','receipt',15)$q$,'stock_request_conflict');
SELECT pg_temp.reject($q$SELECT pg_temp.move(gen_random_uuid(),'shipment',-6)$q$,'stock_quantity_out_of_range');
SELECT pg_temp.reject($q$SELECT pg_temp.move(gen_random_uuid(),'shipment',-1,'other')$q$,'stock_lot_scope_or_unit');
SELECT pg_temp.reject($q$SELECT pg_temp.move(gen_random_uuid(),'shipment',-1,'company','Cajas')$q$,'stock_lot_scope_or_unit');
SELECT pg_temp.reject($q$SELECT pg_temp.move(gen_random_uuid(),'adjustment',0.0001)$q$,'invalid_stock_movement');
SELECT pg_temp.assert_true((SELECT count(*)=2 FROM private.wls_stock_movements WHERE tenant_id=pg_temp.id('tenant'))
 AND (SELECT qty_on_hand=8 AND qty_reserved=3 FROM public.inventory_lots WHERE id=pg_temp.id('lot')),
 'reject and retry leave stock and ledger unchanged');

SELECT pg_temp.reject($q$SELECT pg_temp.reserve('first',gen_random_uuid(),repeat('a',64),'OTHER')$q$,'pmt_series_not_configured');
SELECT pg_temp.reject($q$SELECT pg_temp.reserve('first',gen_random_uuid(),repeat('a',64),'PMT','other')$q$,'pmt_draft_scope_mismatch');
SELECT pg_temp.assert_true((pg_temp.reserve('first','00000000-0000-4000-8000-000000000003')).folio=70,'approved PMT starting folio');
SELECT pg_temp.assert_true((pg_temp.reserve('second','00000000-0000-4000-8000-000000000004')).folio=71,'next PMT');
SELECT pg_temp.assert_true((pg_temp.reserve('first','00000000-0000-4000-8000-000000000003')).folio=70,'retry retains PMT');
SELECT pg_temp.reject($q$SELECT pg_temp.reserve('first','00000000-0000-4000-8000-000000000003',repeat('b',64))$q$,'pmt_reservation_conflict');
SELECT pg_temp.reject($q$SELECT pg_temp.reserve('first',gen_random_uuid())$q$,'pmt_reservation_conflict');
SELECT pg_temp.reject($q$SELECT pg_temp.reserve('first','00000000-0000-4000-8000-000000000003',repeat('a',64),'OTHER')$q$,'pmt_reservation_conflict');
SELECT pg_temp.assert_true((SELECT next_folio=72 FROM private.wls_pmt_series WHERE serie='PMT' AND tenant_id=pg_temp.id('tenant'))
 AND (SELECT count(*)=2 FROM private.wls_pmt_reservations WHERE tenant_id=pg_temp.id('tenant'))
 AND (SELECT count(*)=2 FROM public.billing_cfdis WHERE tenant_id=pg_temp.id('tenant') AND uuid IS NULL AND status='draft'),
 'allocation does not stamp or duplicate a CFDI');

SELECT pg_temp.assert_true(NOT EXISTS (
 SELECT FROM unnest(ARRAY['anon','authenticated','service_role']) AS roles(role_name)
 WHERE has_function_privilege(role_name,'private.wls_apply_stock_movement(uuid,uuid,uuid,uuid,uuid,text,text,numeric,text)','EXECUTE')
    OR has_function_privilege(role_name,'private.wls_reserve_pmt_folio(uuid,uuid,uuid,uuid,text,text)','EXECUTE')
    OR has_table_privilege(role_name,'private.wls_pmt_series','SELECT,INSERT')
    OR has_table_privilege(role_name,'private.wls_stock_movements','SELECT,INSERT')
    OR has_table_privilege(role_name,'private.wls_pmt_reservations','SELECT,INSERT')
), 'the draft primitives remain private');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',pg_temp.id('actor')::text,true) IS NOT NULL;
SELECT pg_temp.assert_true((SELECT result->>'total'='1' AND
 result->'rows'->0->>'sku'='DEMO-SKU' AND result->'rows'->0->>'qty_on_hand'='8.000'
 AND NOT (result->'rows'->0 ?| ARRAY['unit_cost','currency'])
 FROM public.rpc_wls_inventory_lots(pg_temp.id('tenant'),pg_temp.id('company'),'demo-sku') AS result),
 'explicit actor sees only the classified company row without costs');
SELECT pg_temp.assert_true((SELECT result->>'total'='1' AND result->'rows'='[]'::jsonb
 FROM public.rpc_wls_inventory_lots(pg_temp.id('tenant'),pg_temp.id('company'),'',1,1) AS result),
 'pagination retains only the matching company total');
SELECT pg_temp.assert_true((SELECT result->>'total'='0'
 FROM public.rpc_wls_inventory_lots(pg_temp.id('tenant'),pg_temp.id('company'),'DEMO-SKU-OTHER') AS result),
 'a search cannot find another company');
SELECT pg_temp.assert_true(public.rpc_wls_inventory_lots(pg_temp.id('tenant'),pg_temp.id('other'))->>'error'='unauthorized',
 'direct company swap denied');
SELECT pg_temp.assert_true(public.rpc_wls_inventory_lots(gen_random_uuid(),pg_temp.id('company'))->>'error'='unauthorized',
 'tenant swap denied');
SELECT pg_temp.assert_true((SELECT result->'pedimento'->>'pedimento_number'='SYNTHETIC-A'
 AND result->'descargos'->0->>'sku'='DEMO-SKU'
 AND NOT (result->'pedimento' ?| ARRAY['total_value','currency'])
 FROM public.rpc_wls_customs_pedimento(pg_temp.id('tenant'),pg_temp.id('company'),pg_temp.id('pedimento_a')) AS result),
 'customs detail exposes only the scoped pedimento and coherent line without amounts');
SELECT pg_temp.assert_true(public.rpc_wls_customs_pedimento(pg_temp.id('tenant'),pg_temp.id('company'),pg_temp.id('pedimento_b'))->>'error'
 ='not_found_or_unauthorized','cross-company pedimento ID denied');
SELECT pg_temp.assert_true(public.rpc_wls_customs_pedimento(pg_temp.id('tenant'),pg_temp.id('company'),pg_temp.id('pedimento_pending'))->>'error'
 ='customs_classification_pending','cross-company descargo makes the detail unreadable');
SELECT set_config('request.jwt.claim.sub',pg_temp.id('other_actor')::text,true) IS NOT NULL;
SELECT pg_temp.assert_true(public.rpc_wls_inventory_lots(pg_temp.id('tenant'),pg_temp.id('company'))->>'error'='unauthorized',
 'finance membership without the inventory grant denied');
SELECT pg_temp.assert_true(public.rpc_wls_customs_pedimento(pg_temp.id('tenant'),pg_temp.id('company'),pg_temp.id('pedimento_a'))->>'error'
 ='unauthorized','company membership alone does not grant customs access');
RESET ROLE;

SELECT 'WLS_V21_FOUNDATIONS=PASS';
ROLLBACK;
