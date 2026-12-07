\set ON_ERROR_STOP on
-- Ejecutar en Supabase local después de la migración. El lote SQL se revierte.
BEGIN;
SET LOCAL ROLE rotero_company_access_owner;
GRANT INSERT,UPDATE ON public.companies,public.membership_company_access,public.membership_company_capabilities TO postgres;
RESET ROLE;
SET LOCAL ROLE rotero_operations_read_owner;
GRANT INSERT,SELECT ON private.operation_company_classification_events TO postgres;
RESET ROLE;

CREATE FUNCTION pg_temp.area_seed(first_user uuid, second_user uuid, alien uuid, director1 uuid, director2 uuid,
    quotes uuid, billing uuid, treasury uuid, traffic uuid, monitor uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE t uuid; a uuid; b uuid; ca uuid; cb uuid; va uuid; partner_a uuid; partner_b uuid; provider uuid; op uuid; ob uuid; ev uuid; cfdi uuid;
BEGIN
    INSERT INTO public.tenants(name,slug) VALUES('Área QA','area-qa-'||gen_random_uuid()) RETURNING id INTO t;
    INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
    VALUES(t,'Empresa A QA','Empresa A QA','AAA010101AA1','active') RETURNING id INTO a;
    INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
    VALUES(t,'Empresa B QA','Empresa B QA','BBB010101BB1','active') RETURNING id INTO b;

    INSERT INTO public.memberships(user_id,tenant_id,role)
    VALUES (first_user,t,'operator'),(second_user,t,'operator'),(alien,t,'operator'),(director1,t,'admin'),(director2,t,'admin'),
        (quotes,t,'operator'),(billing,t,'finance'),(treasury,t,'finance'),(traffic,t,'operator'),(monitor,t,'operator');
    INSERT INTO private.delivery_tenant_cutovers(tenant_id,enabled,approval_reference,approved_by)
    VALUES(t,true,'fixture area QA',director1);
    INSERT INTO private.wls_user_areas(tenant_id,user_id,area)
    VALUES(t,first_user,'partners'),(t,second_user,'partners'),(t,alien,'partners'),(t,director1,'direction'),
        (t,director2,'direction'),(t,quotes,'quotes'),(t,billing,'billing'),(t,treasury,'treasury'),(t,traffic,'traffic'),(t,monitor,'monitoring');
    INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by)
    SELECT t,u,c,director1 FROM (VALUES (first_user,a),(second_user,a),(alien,b),(director1,a),(director2,a),
        (quotes,a),(billing,a),(treasury,a),(traffic,a),(monitor,a)) identities(u,c);
    INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,approval_reference,granted_by)
    SELECT t,u,c,cap,'fixture area QA',director1 FROM (VALUES
        (first_user,a,'partners.read'),(first_user,a,'partners.write'),(first_user,a,'operations.read'),(first_user,a,'export.operational'),(first_user,a,'tracking.monitor'),
        (second_user,a,'partners.read'),(second_user,a,'partners.write'),(alien,b,'partners.read'),(alien,b,'partners.write'),
        (director1,a,'operations.read'),(director1,a,'partners.read'),(director1,a,'partners.write'),(director1,a,'pipeline.read'),(director1,a,'tracking.manage'),
        (director2,a,'operations.read'),(director2,a,'partners.read'),(director2,a,'pipeline.read'),
        (quotes,a,'pipeline.read'),(quotes,a,'pipeline.write'),(quotes,a,'pipeline.approve'),(quotes,a,'operations.capture'),
        (billing,a,'billing.document.read'),(billing,a,'fiscal.payment'),(billing,a,'receivables.read'),(billing,a,'export.receivables'),
        (treasury,a,'receivables.read'),(treasury,a,'receivables.collect'),(treasury,a,'billing.document.read'),
        (traffic,a,'operations.read'),(traffic,a,'export.operational'),(monitor,a,'tracking.monitor')
    ) capabilities(u,c,cap);

    INSERT INTO public.customers(tenant_id,display_name) VALUES(t,'Cliente A QA') RETURNING id INTO ca;
    INSERT INTO public.customers(tenant_id,display_name) VALUES(t,'Cliente B QA') RETURNING id INTO cb;
    INSERT INTO public.logistics_providers(tenant_id,display_name) VALUES(t,'Proveedor A QA') RETURNING id INTO va;
    INSERT INTO private.wls_company_partners(tenant_id,company_id,customer_id) VALUES(t,a,ca) RETURNING id INTO partner_a;
    INSERT INTO private.wls_company_partners(tenant_id,company_id,customer_id) VALUES(t,b,cb) RETURNING id INTO partner_b;
    INSERT INTO private.wls_company_partners(tenant_id,company_id,provider_id) VALUES(t,a,va) RETURNING id INTO provider;

    INSERT INTO public.operations(tenant_id,reference_code,route_summary,status,customer_id,provider_id,provider_cost_amount,customer_price_amount)
    VALUES(t,'AREA-A','QA Norte','assigned',ca,va,780,1000) RETURNING id INTO op;
    INSERT INTO private.operation_company_classification_events(tenant_id,operation_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
    VALUES(t,op,a,'resolved','verified_source_record','fixture area QA',director1) RETURNING id INTO ev;
    UPDATE public.operations SET company_id=a,company_classification_status='resolved',company_classification_event_id=ev WHERE id=op;
    INSERT INTO public.operations(tenant_id,reference_code,route_summary,status,customer_id,provider_cost_amount,customer_price_amount)
    VALUES(t,'AREA-B','QA Sur','planned',cb,250,1000) RETURNING id INTO ob;
    INSERT INTO private.operation_company_classification_events(tenant_id,operation_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
    VALUES(t,ob,b,'resolved','verified_source_record','fixture area QA',director1) RETURNING id INTO ev;
    UPDATE public.operations SET company_id=b,company_classification_status='resolved',company_classification_event_id=ev WHERE id=ob;
    INSERT INTO public.billing_cfdis(tenant_id,operation_id,rfc_emisor,rfc_receptor,receptor_name,folio,total,subtotal,notes)
    VALUES(t,op,'AAA010101AA1','CCC010101CC1','Receptor A QA','CFDI-A-QA',116,100,'SYNTHETIC_PRIVATE_FISCAL_CANARY') RETURNING id INTO cfdi;
    INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
    VALUES(t,'billing_cfdis',cfdi,a,'synthetic fiscal sample',director1) RETURNING id INTO ev;
    UPDATE public.billing_cfdis SET company_id=a,company_classification_status='resolved',company_classification_event_id=ev WHERE id=cfdi;
    INSERT INTO public.billing_cfdis(tenant_id,operation_id,rfc_emisor,rfc_receptor,receptor_name,folio,total,subtotal)
    VALUES(t,ob,'BBB010101BB1','CCC010101CC1','Receptor B QA','CFDI-B-QA',232,200) RETURNING id INTO cfdi;
    INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
    VALUES(t,'billing_cfdis',cfdi,b,'synthetic fiscal sample',director1) RETURNING id INTO ev;
    UPDATE public.billing_cfdis SET company_id=b,company_classification_status='resolved',company_classification_event_id=ev WHERE id=cfdi;

    RETURN jsonb_build_object('tenant',t,'a',a,'b',b,'partner_a',partner_a,'partner_b',partner_b,'provider',provider,
        'op',op,'ob',ob,'customer_a',ca,'customer_b',cb);
END $$;

-- Inicio de la suite transaccional.
CREATE FUNCTION pg_temp.check_area(ok boolean,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'area assertion: %',label; END IF;
    PERFORM set_config('wls_area.checks',(coalesce(nullif(current_setting('wls_area.checks',true),''),'0')::integer+1)::text,true);
END $$;
CREATE FUNCTION pg_temp.area_id(key text) RETURNS uuid LANGUAGE sql AS $$
    SELECT (current_setting('wls_area.ids')::jsonb->>key)::uuid
$$;
CREATE FUNCTION pg_temp.area_actor(who text,company text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE user_id uuid:=pg_temp.area_id(who); cid uuid:=pg_temp.area_id(company);
BEGIN
    PERFORM set_config('request.jwt.claim.sub',user_id::text,true);
    PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',user_id,'role','authenticated','iss','https://synthetic-access.invalid/auth/v1')::text,true);
    PERFORM set_config('request.headers',jsonb_build_object('x-rotero-scope','company','x-rotero-company-id',cid)::text,true);
END $$;
DO $$
DECLARE accounts jsonb; ids jsonb;
BEGIN
    SELECT jsonb_object_agg(n,gen_random_uuid()) INTO accounts FROM unnest(ARRAY['first','second','alien','director1','director2','quotes','billing','treasury','traffic','monitor']) n;
    INSERT INTO auth.users(id,email) SELECT v::uuid,k||'@example.test' FROM jsonb_each_text(accounts) AS entry(k,v);
    ids:=accounts||pg_temp.area_seed((accounts->>'first')::uuid,(accounts->>'second')::uuid,(accounts->>'alien')::uuid,
        (accounts->>'director1')::uuid,(accounts->>'director2')::uuid,(accounts->>'quotes')::uuid,(accounts->>'billing')::uuid,
        (accounts->>'treasury')::uuid,(accounts->>'traffic')::uuid,(accounts->>'monitor')::uuid);
    PERFORM set_config('wls_area.ids',ids::text,true);
END $$;
CREATE FUNCTION pg_temp.partner_detail(p text DEFAULT 'partner_a',c text DEFAULT 'a') RETURNS jsonb LANGUAGE sql AS $$
    SELECT public.rpc_wls_partner_detail(pg_temp.area_id('tenant'),pg_temp.area_id(c),pg_temp.area_id(p))
$$;
CREATE FUNCTION pg_temp.edit_partner(v bigint,patch jsonb,p text DEFAULT 'partner_a',c text DEFAULT 'a') RETURNS jsonb LANGUAGE sql AS $$
    SELECT public.rpc_wls_partner_update(pg_temp.area_id('tenant'),pg_temp.area_id(c),pg_temp.area_id(p),v,patch)
$$;
SELECT pg_temp.check_area(NOT has_function_privilege('anon','public.rpc_wls_partner_detail(uuid,uuid,uuid,integer)','execute'),'anonymous execute denied');
SELECT pg_temp.check_area(NOT has_table_privilege('authenticated','private.wls_partner_changes','INSERT,UPDATE,DELETE'),'audit immutable to API');
SELECT pg_temp.check_area(NOT has_table_privilege('authenticated','private.wls_user_areas','UPDATE'),'area is administrator controlled');
SELECT pg_temp.check_area(NOT has_table_privilege('authenticated','private.wls_company_partners','SELECT,UPDATE'),'private partner rows');
SELECT pg_temp.check_area(private.wls_margin_percent(720,0) IS NULL AND private.wls_margin_percent(NULL,100) IS NULL,'zero/missing margin');
SET LOCAL ROLE authenticated;
SELECT pg_temp.area_actor('first','a');
SELECT pg_temp.check_area(public.rpc_delivery_context(pg_temp.area_id('tenant'))->>'area'='partners','area from authenticated session');
SELECT pg_temp.check_area(pg_temp.partner_detail()->>'revision'='0','first opens shared detail');
SELECT pg_temp.check_area((pg_temp.partner_detail()#>>'{margins,0,percentage}')::numeric=22,'first sees percentage only');
SELECT pg_temp.check_area(NOT (pg_temp.partner_detail()#>'{margins,0}') ?| ARRAY['provider_cost_amount','customer_price_amount','balance','payroll'],'restricted economics omitted');
SELECT pg_temp.check_area(pg_temp.partner_detail('partner_b')->>'error'='not_found','cross-company direct ID');
SELECT pg_temp.check_area(pg_temp.partner_detail('partner_b','b')->>'error'='unauthorized','cross-company scope');
SELECT pg_temp.check_area(pg_temp.edit_partner(0,'{"notes":"Primera edición"}')->>'revision'='1','first saves note');
SELECT pg_temp.check_area(pg_temp.edit_partner(1,'{"notes":"Primera edición"}')->>'revision'='1','no-op creates no revision');
SELECT pg_temp.check_area(pg_temp.edit_partner(1,'{"actor_id":"spoof"}')->>'error'='invalid_payload','cannot impersonate actor');
SELECT pg_temp.check_area(pg_temp.edit_partner(1,'{"contacts":[{"name":"QA","bank_account":"forbidden"}]}')->>'error'='invalid_contacts','contacts allowlist');
SELECT pg_temp.check_area(public.rpc_delivery_operations_page(pg_temp.area_id('tenant'))->>'error'='unauthorized','operations API area limit despite prior grant');
SELECT pg_temp.check_area(public.rpc_delivery_operations_page(pg_temp.area_id('tenant'),'',NULL,50,true)->>'error'='unauthorized','operational export denied despite prior grant');
SELECT pg_temp.check_area(public.rpc_delivery_receivables_page(pg_temp.area_id('tenant'),'',NULL,50,true)->>'error'='unauthorized','financial export denied');
SELECT pg_temp.check_area(NOT has_table_privilege('authenticated','public.operations','SELECT'),'raw operations path denies rows');
SELECT pg_temp.area_actor('second','a');
SELECT pg_temp.check_area(pg_temp.partner_detail()->>'notes'='Primera edición','second sees first edit');
SELECT pg_temp.check_area(pg_temp.edit_partner(0,'{"notes":"Edición obsoleta"}')->>'error'='revision_conflict','stale version rejected');
SELECT pg_temp.check_area(pg_temp.edit_partner(1,'{"follow_up":"Segunda edición","contacts":[{"name":"Contacto QA"}]}')->>'revision'='2','second edits without reassignment');
SELECT pg_temp.check_area((pg_temp.partner_detail()#>>'{history,0,actor_id}')::uuid=pg_temp.area_id('second')
    AND (pg_temp.partner_detail()#>>'{history,1,actor_id}')::uuid=pg_temp.area_id('first'),'history records two effective actors');
SELECT pg_temp.check_area(pg_temp.partner_detail()->>'notes'='Primera edición' AND pg_temp.partner_detail()->>'follow_up'='Segunda edición','first edit not overwritten');
SELECT pg_temp.check_area((pg_temp.partner_detail('provider')#>>'{margins,0,percentage}')::numeric=22,'provider sees operating margin');
SELECT pg_temp.check_area(pg_temp.edit_partner(0,'{"follow_up":"Proveedor QA"}','provider')->>'revision'='1','shared provider edit');
SELECT pg_temp.area_actor('alien','b');
SELECT pg_temp.check_area(pg_temp.edit_partner(0,'{"notes":"Invasión"}','partner_a','b')->>'error'='not_found','alien write denied');
SELECT pg_temp.check_area(pg_temp.partner_detail('partner_b','b')->>'label'='Cliente B QA','other company can read own');
SELECT pg_temp.area_actor('director1','a');
SELECT pg_temp.check_area(public.rpc_delivery_context(pg_temp.area_id('tenant'))->>'area'='direction','first director lands at dashboard');
SELECT pg_temp.check_area(public.rpc_delivery_dashboard(pg_temp.area_id('tenant')) ? 'operations','first director dashboard API');
SELECT pg_temp.check_area(jsonb_array_length(public.rpc_wls_monitor_detail(pg_temp.area_id('tenant'),pg_temp.area_id('a'),pg_temp.area_id('op'))->'candidates')=1,
    'assignment candidates honor area and grant');
SELECT pg_temp.check_area(public.rpc_wls_monitor_assign(pg_temp.area_id('tenant'),pg_temp.area_id('a'),pg_temp.area_id('op'),NULL,pg_temp.area_id('monitor'))->>'assignment_id' IS NOT NULL,'supervisor assigns explicit monitor');
SELECT pg_temp.area_actor('monitor','a');
SELECT pg_temp.check_area((public.rpc_wls_monitor_detail(pg_temp.area_id('tenant'),pg_temp.area_id('a'),pg_temp.area_id('op'))->>'operating_margin_percent')::numeric=22,
    'assigned monitor receives percentage only');
SELECT pg_temp.check_area(NOT (public.rpc_wls_monitor_detail(pg_temp.area_id('tenant'),pg_temp.area_id('a'),pg_temp.area_id('op'))->'operation') ?|
    ARRAY['provider_cost_amount','customer_price_amount'],'monitor cannot see raw costs');
SELECT pg_temp.check_area(public.rpc_wls_monitor_detail(pg_temp.area_id('tenant'),pg_temp.area_id('a'),pg_temp.area_id('ob'))->>'error'='unauthorized',
    'monitor cannot read another company');
SELECT pg_temp.area_actor('director2','a');
SELECT pg_temp.check_area(public.rpc_delivery_dashboard(pg_temp.area_id('tenant')) ? 'operations','second director dashboard API');
SELECT pg_temp.check_area(pg_temp.edit_partner(2,'{"notes":"QA"}')->>'error'='unauthorized','read-only partner user cannot edit');
SELECT pg_temp.area_actor('quotes','a');
SELECT pg_temp.check_area(jsonb_array_length(public.rpc_wls_module_list(pg_temp.area_id('tenant'),pg_temp.area_id('a'),'commercial')->'choices')=1,'commercial operator sees own company choices');
SELECT pg_temp.check_area(public.rpc_wls_module_action(pg_temp.area_id('tenant'),pg_temp.area_id('a'),'commercial','create',NULL,gen_random_uuid(),
    jsonb_build_object('label','Cruce QA','customer_id',pg_temp.area_id('customer_b')))->>'error'='invalid_customer_or_label','commercial rejects another company customer');
DO $$
DECLARE t uuid:=pg_temp.area_id('tenant'); c uuid:=pg_temp.area_id('a'); deal uuid; reply jsonb;
BEGIN
    reply:=public.rpc_wls_module_action(t,c,'commercial','create',NULL,gen_random_uuid(),
        jsonb_build_object('label','Cotización sin precio QA','customer_id',pg_temp.area_id('customer_a'),
            'service_type','Carga general QA','origin','Monterrey','origin_state','Nuevo León','origin_country','MX',
            'destination','Saltillo','destination_state','Coahuila','destination_country','MX',
            'cargo','Carga sintética','window_start',now()+interval '1 day','window_end',now()+interval '26 hours'));
    deal:=(reply->>'id')::uuid;
    PERFORM pg_temp.check_area(deal IS NOT NULL,'operator creates quote without admin');
    reply:=public.rpc_wls_module_action(t,c,'commercial','submit',deal,gen_random_uuid(),'{}');
    PERFORM pg_temp.check_area(reply->>'error' IS NULL,'operator submits quote without admin');
    reply:=public.rpc_wls_module_action(t,c,'commercial','approve',deal,gen_random_uuid(),'{}');
    PERFORM pg_temp.check_area(reply->>'error' IS NULL,'operator approves with pipeline.approve');
    reply:=public.rpc_wls_module_action(t,c,'commercial','convert',deal,gen_random_uuid(),'{}');
    PERFORM pg_temp.check_area(reply->>'operation_id' IS NOT NULL,'operator converts via explicit capabilities');
END $$;
SELECT pg_temp.check_area(public.rpc_delivery_create_operation_once(pg_temp.area_id('tenant'),gen_random_uuid(),'NO-OP-AREA')->>'error'='unauthorized','quote conversion grant cannot capture directly');
SELECT pg_temp.area_actor('billing','a');
SELECT pg_temp.check_area(public.rpc_delivery_receivables_page(pg_temp.area_id('tenant'))->>'error'='unauthorized','billing cannot use treasury API');
SELECT pg_temp.check_area((public.rpc_wls_billing_workspace(pg_temp.area_id('tenant'),pg_temp.area_id('a'))#>>'{documents,0,folio}')='CFDI-A-QA',
    'billing has own fiscal document');
SELECT pg_temp.check_area(jsonb_array_length(public.rpc_wls_billing_workspace(pg_temp.area_id('tenant'),pg_temp.area_id('a'))->'documents')=1,
    'foreign company CFDI omitted');
SELECT pg_temp.check_area(public.rpc_wls_billing_workspace(pg_temp.area_id('tenant'),pg_temp.area_id('a'))->>'complements_allowed'='true',
    'complement capability is explicit');
SELECT pg_temp.check_area(public.rpc_wls_billing_workspace(pg_temp.area_id('tenant'),pg_temp.area_id('a'))::text NOT LIKE '%SYNTHETIC_PRIVATE_FISCAL_CANARY%',
    'billing projection omits free text');
SELECT pg_temp.check_area(public.rpc_wls_billing_workspace(pg_temp.area_id('tenant'),pg_temp.area_id('b'))->>'error'='unauthorized',
    'billing cannot switch to another company by RPC');
SELECT pg_temp.area_actor('treasury','a');
SELECT pg_temp.check_area(public.rpc_wls_billing_workspace(pg_temp.area_id('tenant'),pg_temp.area_id('a'))->>'error'='unauthorized','treasury cannot read fiscal data despite existing grant');
SELECT pg_temp.check_area(public.rpc_delivery_receivables_page(pg_temp.area_id('tenant')) ? 'items','treasury sees authorized receivables');
SELECT pg_temp.check_area(public.rpc_delivery_receivables_page(pg_temp.area_id('tenant'),'',NULL,50,true)->>'error'='unauthorized','treasury export requires its own grant');
SELECT pg_temp.area_actor('traffic','a');
SELECT pg_temp.check_area((public.rpc_delivery_operation_workflow(pg_temp.area_id('tenant'),pg_temp.area_id('op'))->>'operating_margin_percent')::numeric=22,'operation detail percentage');
SELECT pg_temp.check_area(NOT public.rpc_delivery_operation_workflow(pg_temp.area_id('tenant'),pg_temp.area_id('op')) ?| ARRAY['provider_cost_amount','customer_price_amount'],'operation detail hides raw amounts');
SELECT pg_temp.check_area(public.rpc_delivery_operation_workflow(pg_temp.area_id('tenant'),pg_temp.area_id('ob'))->>'error'='unauthorized','operation detail denies foreign company');
RESET ROLE;
SELECT current_setting('wls_area.checks') AS checks_approved;
ROLLBACK;
