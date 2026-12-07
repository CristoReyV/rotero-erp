\set ON_ERROR_STOP on
-- Run on a disposable local database after 20261207150000. Everything rolls back.
BEGIN;
CREATE FUNCTION pg_temp.ok(v boolean,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'monitoring assertion: %',label; END IF;
    PERFORM set_config('mon.assertions',(COALESCE(NULLIF(current_setting('mon.assertions',true),''),'0')::int+1)::text,true);
END $$;
CREATE FUNCTION pg_temp.id(k text) RETURNS uuid LANGUAGE sql AS $$
    SELECT current_setting('mon.'||k)::uuid
$$;
CREATE FUNCTION pg_temp.actor(u uuid,c uuid,mode text DEFAULT 'company') RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('request.jwt.claim.sub',u::text,true);
    PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','iss','https://monitoring-qa.example.test/auth/v1')::text,true);
    PERFORM set_config('request.headers',jsonb_build_object('x-rotero-scope',mode,'x-rotero-company-id',c,
        'x-rotero-company-ids',jsonb_build_array(c)::text)::text,true);
END $$;
SET LOCAL ROLE rotero_company_access_owner;
GRANT INSERT,UPDATE ON public.companies,public.membership_company_access,public.membership_company_capabilities TO postgres;
RESET ROLE;
SET LOCAL ROLE rotero_operations_read_owner;
GRANT INSERT,SELECT ON private.operation_company_classification_events TO postgres;
RESET ROLE;
CREATE FUNCTION pg_temp.op(t uuid,c uuid,ref text,u uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE o uuid; e uuid;
BEGIN
    INSERT INTO public.operations(tenant_id,reference_code,route_summary,status,provider_cost_amount,external_vehicle)
    VALUES(t,ref,'Tramo QA', 'in_transit',77777.17,'{"reference":"UNIDAD-QA"}'::jsonb) RETURNING id INTO o;
    INSERT INTO private.operation_company_classification_events(tenant_id,operation_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
    VALUES(t,o,c,'resolved','verified_source_record','synthetic-only',u) RETURNING id INTO e;
    UPDATE public.operations SET company_id=c,company_classification_status='resolved',company_classification_event_id=e WHERE id=o;
    RETURN o;
END $$;
DO $$
DECLARE t uuid; x uuid; a uuid; b uuid; xc uuid; manager uuid:=gen_random_uuid(); first uuid:=gen_random_uuid();
        second uuid:=gen_random_uuid(); foreign_monitor uuid:=gen_random_uuid(); reader uuid:=gen_random_uuid();
BEGIN
    INSERT INTO public.tenants(name,slug) VALUES('Monitoring QA','mon-'||gen_random_uuid()) RETURNING id INTO t;
    INSERT INTO public.tenants(name,slug) VALUES('Monitoring Other','mon-'||gen_random_uuid()) RETURNING id INTO x;
    INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status) VALUES(t,'A','Synthetic A','AAA010101AA1','active') RETURNING id INTO a;
    INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status) VALUES(t,'B','Synthetic B','BBB010101BB1','active') RETURNING id INTO b;
    INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status) VALUES(x,'X','Synthetic X','XXX010101XX1','active') RETURNING id INTO xc;
    INSERT INTO auth.users(id,email,raw_user_meta_data)
    SELECT u,u||'@example.test',jsonb_build_object('full_name',n)
    FROM (VALUES(manager,'Supervisión QA'),(first,'Monitor 1 QA'),(second,'Monitor 2 QA'),(foreign_monitor,'Monitor B QA'),(reader,'Lector QA')) v(u,n);
    INSERT INTO public.memberships(user_id,tenant_id,role)
    VALUES(manager,t,'admin'),(first,t,'operator'),(second,t,'operator'),(foreign_monitor,t,'operator'),(reader,t,'operator');
    INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by)
    VALUES(t,manager,a,manager),(t,first,a,manager),(t,second,a,manager),(t,foreign_monitor,b,manager),(t,reader,a,manager);
    INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,approval_reference,granted_by)
    SELECT t,u,c,cap,'monitor QA',manager FROM (VALUES(manager,a,'operations.read'),(manager,a,'tracking.manage'),
        (first,a,'tracking.monitor'),(second,a,'tracking.monitor'),(foreign_monitor,b,'tracking.monitor'),(reader,a,'operations.read')) v(u,c,cap);
    INSERT INTO private.delivery_tenant_cutovers(tenant_id,enabled,approval_reference,approved_by)
    VALUES(t,true,'monitor QA',manager),(x,true,'monitor QA',manager);
    PERFORM set_config('mon.t',t::text,true);
    PERFORM set_config('mon.x',x::text,true);
    PERFORM set_config('mon.a',a::text,true);
    PERFORM set_config('mon.b',b::text,true);
    PERFORM set_config('mon.xc',xc::text,true);
    PERFORM set_config('mon.manager',manager::text,true);
    PERFORM set_config('mon.first',first::text,true);
    PERFORM set_config('mon.second',second::text,true);
    PERFORM set_config('mon.foreign',foreign_monitor::text,true);
    PERFORM set_config('mon.reader',reader::text,true);
    PERFORM set_config('mon.op',pg_temp.op(t,a,'MON-QA-A',manager)::text,true);
    PERFORM set_config('mon.unassigned',pg_temp.op(t,a,'MON-NOT-ASSIGNED',manager)::text,true);
    PERFORM set_config('mon.ob',pg_temp.op(t,b,'MON-QA-B',manager)::text,true);
    PERFORM set_config('mon.ox',pg_temp.op(x,xc,'MON-QA-X',manager)::text,true);
    PERFORM set_config('mon.request',gen_random_uuid()::text,true);
END $$;

CREATE FUNCTION pg_temp.detail(o uuid DEFAULT pg_temp.id('op')) RETURNS jsonb LANGUAGE sql AS $$
    SELECT public.rpc_wls_monitor_detail(pg_temp.id('t'),pg_temp.id('a'),o)
$$;
CREATE FUNCTION pg_temp.publish(k uuid,a uuid,stamp timestamptz,lat double precision,lng double precision,
    label text DEFAULT 'Punto simulado',comment text DEFAULT 'Sólo monitoreo',source text DEFAULT 'provider_gps',
    acc double precision DEFAULT 12) RETURNS jsonb LANGUAGE sql AS $$
    SELECT public.rpc_wls_monitor_publish(pg_temp.id('t'),pg_temp.id('a'),pg_temp.id('op'),a,k,stamp,
        'delivery_reported',source,label,comment,lat,lng,acc)
$$;

SET LOCAL ROLE authenticated;
SELECT pg_temp.actor(pg_temp.id('manager'),pg_temp.id('a'));
SELECT pg_temp.ok(jsonb_array_length(pg_temp.detail()->'candidates')=2,'only eligible monitors in A appear as candidates');
SELECT pg_temp.ok(NOT (pg_temp.detail()::text LIKE '%@example.test%'),'no email in read model');
SELECT pg_temp.ok(public.rpc_wls_monitor_assign(pg_temp.id('t'),pg_temp.id('a'),pg_temp.id('op'),NULL,pg_temp.id('foreign'))->>'error'='ineligible_monitor','cannot assign a monitor from B');
SELECT set_config('mon.assignment',public.rpc_wls_monitor_assign(pg_temp.id('t'),pg_temp.id('a'),pg_temp.id('op'),NULL,pg_temp.id('first'))->>'assignment_id',true);
SELECT pg_temp.ok(pg_temp.id('assignment') IS NOT NULL,'supervisor assigns A');
SELECT pg_temp.ok(pg_temp.publish(pg_temp.id('request'),pg_temp.id('assignment'),now(),19.1,-99.1)->>'error'='unauthorized','supervisor cannot publish without monitor grant');
SELECT pg_temp.ok(NOT has_function_privilege('anon','public.rpc_wls_monitor_detail(uuid,uuid,uuid,integer)','EXECUTE'),'no anonymous RPC');
SELECT pg_temp.ok(NOT has_function_privilege('service_role','public.rpc_wls_monitor_assign(uuid,uuid,uuid,uuid,uuid)','EXECUTE'),'no service-role RPC grant');
SELECT pg_temp.ok(NOT has_table_privilege('authenticated','private.wls_monitor_reports','INSERT')
    AND NOT has_table_privilege('authenticated','private.wls_monitor_reports','SELECT'),'reports inaccessible directly');
SELECT set_config('mon.public_token',public.rpc_delivery_tracking_action(pg_temp.id('t'),pg_temp.id('op'),'public:read',1,'issue')->>'token',true);

SELECT pg_temp.actor(pg_temp.id('first'),pg_temp.id('a'));
SELECT pg_temp.ok(public.rpc_delivery_context(pg_temp.id('t'))->'companies'->0->'capabilities' ? 'tracking.monitor','company context includes the new grant');
SELECT pg_temp.ok(jsonb_array_length(public.rpc_wls_monitor_queue(pg_temp.id('t'),pg_temp.id('a'))->'items')=1,'monitor queue contains only their shipment');
SELECT pg_temp.ok(pg_temp.detail(pg_temp.id('unassigned'))->>'error'='unauthorized','another shipment of A is also denied');
SELECT pg_temp.ok(pg_temp.detail(pg_temp.id('ob'))->>'error'='unauthorized','shipment B cannot be requested from A');
SELECT pg_temp.ok(public.rpc_wls_monitor_detail(pg_temp.id('x'),pg_temp.id('xc'),pg_temp.id('ox'))->>'error'='unauthorized','cross-tenant detail denied');
SELECT pg_temp.ok(public.rpc_wls_monitor_assign(pg_temp.id('t'),pg_temp.id('a'),pg_temp.id('op'),pg_temp.id('assignment'),pg_temp.id('second'))->>'error'='unauthorized','monitor cannot delegate');
SELECT pg_temp.ok(jsonb_array_length(pg_temp.detail()->'candidates')=0,'monitor cannot view the candidates');
SELECT pg_temp.ok((pg_temp.detail()->>'can_publish')::boolean,'assigned monitor can publish');
SELECT pg_temp.ok(pg_temp.detail()->'operation'->>'unit_reference'='UNIDAD-QA','existing unit reference follows the shipment');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now()+interval '10 minutes',19.1,-99.1)->>'error'='invalid_report','future timestamp rejected');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now(),91,-99.1)->>'error'='invalid_report','impossible latitude rejected');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now(),19.1,NULL)->>'error'='invalid_report','incomplete pair rejected');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now(),19.1,-99.1,source=>'simulation')->>'error'='invalid_report','synthetic runtime source cannot be saved');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now(),19.1,-99.1,source=>'manual')->>'error'='invalid_report','manual capture cannot claim measured accuracy');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now(),NULL,NULL,label=>NULL,acc=>NULL)->>'error'='invalid_report','unknown location cannot fabricate a point');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),gen_random_uuid(),now(),19.1,-99.1)->>'error'='assignment_changed','stale assignment denied');

-- Eight explicit synthetic checkpoints; the read model is the one used by the map.
DO $$
DECLARE p record; out jsonb; seen jsonb; d double precision; max_d double precision:=0;
BEGIN
    FOR p IN SELECT * FROM (VALUES
      (1,19.432608::double precision,-99.133209::double precision),(2,19.444052,-99.145028),(3,19.462786,-99.180854),
      (4,19.499392,-99.234417),(5,19.514741,-99.288857),(6,19.531090,-99.323003),
      (7,19.540060,-99.357001),(8,19.552706,-99.402125)) s(i,lat,lng) LOOP
        out:=pg_temp.publish(CASE WHEN p.i=8 THEN pg_temp.id('request') ELSE gen_random_uuid() END,
             pg_temp.id('assignment'),now()-(9-p.i)*interval '5 minutes',p.lat,p.lng);
        PERFORM pg_temp.ok(out ? 'id' AND out->>'duplicate'='false','point accepted '||p.i);
        seen:=pg_temp.detail()->'last_location';
        d:=2*6371008.8*asin(sqrt(least(1.0,
          sin(radians(((seen->>'lat')::double precision-p.lat)/2))^2 +
          cos(radians(p.lat))*cos(radians((seen->>'lat')::double precision))*
          sin(radians(((seen->>'lng')::double precision-p.lng)/2))^2)));
        PERFORM pg_temp.ok(d <= 0.001 AND (seen->>'accuracy_m')::numeric=12,'coordinates round-trip and reported accuracy '||p.i);
        max_d:=greatest(max_d,d);
    END LOOP;
    PERFORM set_config('mon.max_error',max_d::text,true);
END $$;
SELECT pg_temp.ok(pg_temp.publish(pg_temp.id('request'),pg_temp.id('assignment'),now()-interval '5 minutes',19.552706,-99.402125)->>'duplicate'='true','retry returns existing receipt');
SELECT pg_temp.ok(pg_temp.publish(pg_temp.id('request'),pg_temp.id('assignment'),now()-interval '5 minutes',19.552706,-99.402125,
    comment=>'Changed') ->>'error'='request_conflict','same key with changed payload fails');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now()-interval '6 hours',20.1,-100.1) ? 'id','delayed report kept');
SELECT pg_temp.ok(pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now(),NULL,NULL,'Acceso a terminal',source=>'reported',acc=>NULL) ? 'id','text-only report kept, with no fake point');
SELECT pg_temp.ok((pg_temp.detail()->'last_location'->>'lat')::double precision=19.552706 AND
    pg_temp.detail()->'history'->'items'->0->>'location_text'='Acceso a terminal','late or text-only report never replaces last coordinates');
SELECT pg_temp.ok(jsonb_array_length(pg_temp.detail()->'history'->'items')=10,'retry and rejections add no rows');
SELECT pg_temp.ok(NOT (pg_temp.detail()::text LIKE '%77777.17%'),'no finance field in monitoring projection');

SELECT pg_temp.actor(pg_temp.id('reader'),pg_temp.id('a'));
SELECT pg_temp.ok(pg_temp.detail()->>'error'='unauthorized','operations read alone does not expose exact locations');
SELECT pg_temp.actor(pg_temp.id('foreign'),pg_temp.id('b'));
SELECT pg_temp.ok(public.rpc_wls_monitor_detail(pg_temp.id('t'),pg_temp.id('b'),pg_temp.id('op'))->>'error'='unauthorized','monitor of B denied A even with valid own scope');
SELECT pg_temp.actor(pg_temp.id('first'),pg_temp.id('a'),'consolidated');
SELECT pg_temp.ok(pg_temp.detail()->>'error'='unauthorized','consolidated scope denied');
SELECT pg_temp.actor(pg_temp.id('manager'),pg_temp.id('a'));
SELECT set_config('mon.replacement',public.rpc_wls_monitor_assign(pg_temp.id('t'),pg_temp.id('a'),pg_temp.id('op'),pg_temp.id('assignment'),pg_temp.id('second'))->>'assignment_id',true);
SELECT pg_temp.ok(pg_temp.id('replacement')<>pg_temp.id('assignment'),'reassign changes assignment');
SELECT pg_temp.ok(public.rpc_wls_monitor_assign(pg_temp.id('t'),pg_temp.id('a'),pg_temp.id('op'),pg_temp.id('assignment'),NULL)->>'error'='assignment_changed','stale removal cannot undo reassignment');
SELECT pg_temp.actor(pg_temp.id('first'),pg_temp.id('a'));
SELECT pg_temp.ok(pg_temp.detail()->>'error'='unauthorized' AND
    pg_temp.publish(gen_random_uuid(),pg_temp.id('assignment'),now(),19.1,-99.1)->>'error'='unauthorized','former monitor loses read and write');
SELECT pg_temp.actor(pg_temp.id('second'),pg_temp.id('a'));
SELECT pg_temp.ok(jsonb_array_length(pg_temp.detail()->'history'->'items')=10,'new monitor sees continuity of the same shipment');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.ok((public.rpc_get_public_tracking(current_setting('mon.public_token'))->>'status')='success','existing public tracking still available');
SELECT pg_temp.ok(NOT (public.rpc_get_public_tracking(current_setting('mon.public_token'))::text ~ '99\.402125|Acceso a terminal|Sólo monitoreo'),
    'no coordinates or monitor notes in public tracking');
RESET ROLE;
SELECT pg_temp.ok((SELECT status FROM public.operations WHERE id=pg_temp.id('op'))='in_transit','monitor delivery report cannot mark operation delivered');
SELECT pg_temp.ok(NOT EXISTS(SELECT FROM public.tracking_events WHERE operation_id=pg_temp.id('op')),'monitor does not insert driver milestones');

-- Separate smoke of the existing driver GPS RPC, using a different synthetic
-- operation. The normal driver pipeline must not write to the monitor history.
INSERT INTO public.operation_assignment_history(tenant_id,operation_id,change_type,changed_by)
VALUES(pg_temp.id('t'),pg_temp.id('unassigned'),'initial_assignment',pg_temp.id('manager'));
SET LOCAL ROLE authenticated;
SELECT pg_temp.actor(pg_temp.id('manager'),pg_temp.id('a'));
SELECT set_config('mon.driver_token',public.rpc_delivery_tracking_action(pg_temp.id('t'),pg_temp.id('unassigned'),
    'driver:write',1,'issue')->>'token',true);
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.ok((public.rpc_post_driver_event(current_setting('mon.driver_token'),'departure','gps',
    19.432608,-99.133209,12,p_client_timestamp=>now())->>'accepted')='true','simulated GPS goes through existing driver writer');
RESET ROLE;
SELECT pg_temp.ok(EXISTS(SELECT FROM public.tracking_events WHERE operation_id=pg_temp.id('unassigned')
    AND lat=19.432608 AND lng=-99.133209 AND accuracy_m=12 AND source='gps' AND NOT is_suspicious),
    'existing driver writer preserves simulated point and accuracy');
SELECT pg_temp.ok(NOT EXISTS(SELECT FROM private.wls_monitor_reports WHERE operation_id=pg_temp.id('unassigned')),
    'driver GPS is separate from Monitoreo reports');
SELECT pg_temp.ok((SELECT external_vehicle->>'reference' FROM public.operations WHERE id=pg_temp.id('op'))='UNIDAD-QA',
    'monitor writes do not alter assigned unit');
SELECT jsonb_build_object('assertions',current_setting('mon.assertions')::int,'checkpoints',8,
    'max_round_trip_m',current_setting('mon.max_error')::numeric,'stored_reports',10) AS monitoring_result;
ROLLBACK;
