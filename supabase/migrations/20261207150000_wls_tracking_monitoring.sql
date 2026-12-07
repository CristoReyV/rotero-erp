BEGIN;

-- Reuse the company capability and the existing authenticated company context.
SET LOCAL ROLE rotero_company_access_owner;
DO $$
DECLARE rule text;
BEGIN
    SELECT pg_get_constraintdef(oid) INTO STRICT rule
    FROM pg_constraint WHERE conrelid='public.membership_company_capabilities'::regclass
      AND conname='membership_company_capabilities_capability_code_check';
    IF strpos(rule,'''tracking.manage''')=0 OR strpos(rule,'''tracking.monitor''')>0
    THEN RAISE EXCEPTION 'monitor_capability_source_drift'; END IF;
    ALTER TABLE public.membership_company_capabilities DROP CONSTRAINT membership_company_capabilities_capability_code_check;
    EXECUTE 'ALTER TABLE public.membership_company_capabilities ADD CONSTRAINT membership_company_capabilities_capability_code_check '
        || replace(rule,'''tracking.manage''','''tracking.manage'',''tracking.monitor''');
END $$;
RESET ROLE;

DO $$
DECLARE definition text:=pg_get_functiondef('public.rpc_delivery_context(uuid)'::regprocedure);
BEGIN
    IF strpos(definition,'''tracking.manage''')=0 OR strpos(definition,'''tracking.monitor''')>0
    THEN RAISE EXCEPTION 'monitor_context_source_drift'; END IF;
    EXECUTE replace(definition,'''tracking.manage''','''tracking.manage'',''tracking.monitor''');
END $$;

-- This is an internal observation log, not a token or a source of operation transitions.
CREATE TABLE private.wls_monitor_assignments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    company_id uuid NOT NULL,
    operation_id uuid NOT NULL REFERENCES public.operations(id),
    monitor_user_id uuid NOT NULL,
    assigned_by uuid NOT NULL,
    assigned_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    ended_by uuid,
    ended_at timestamptz,
    CHECK ((ended_by IS NULL) = (ended_at IS NULL)),
    UNIQUE(id,tenant_id,company_id,operation_id,monitor_user_id)
);
CREATE UNIQUE INDEX wls_monitor_active_assignment ON private.wls_monitor_assignments(operation_id) WHERE ended_at IS NULL;
CREATE INDEX wls_monitor_assignment_queue ON private.wls_monitor_assignments(tenant_id,company_id,monitor_user_id,operation_id)
    WHERE ended_at IS NULL;

CREATE TABLE private.wls_monitor_reports (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    assignment_id uuid NOT NULL,
    tenant_id uuid NOT NULL,
    company_id uuid NOT NULL,
    operation_id uuid NOT NULL,
    reported_by uuid NOT NULL,
    request_id uuid NOT NULL,
    observed_at timestamptz NOT NULL CHECK (isfinite(observed_at)),
    published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    travel_state text NOT NULL CHECK(travel_state IN ('in_transit','stopped','waiting','loading','unloading','arrived','delivery_reported','incident')),
    source text NOT NULL CHECK(source IN ('provider_gps','reported','manual')),
    location_text text CHECK(char_length(location_text) BETWEEN 1 AND 160),
    note text CHECK(char_length(note) BETWEEN 1 AND 1000),
    lat double precision,
    lng double precision,
    accuracy_m double precision,
    CHECK ((lat IS NULL AND lng IS NULL) OR (lat IS NOT NULL AND lng IS NOT NULL AND lat BETWEEN -90 AND 90 AND lng BETWEEN -180 AND 180)),
    CHECK (location_text IS NOT NULL OR lat IS NOT NULL),
    CHECK (accuracy_m IS NULL OR (source='provider_gps' AND lat IS NOT NULL AND accuracy_m>0 AND accuracy_m<=100000)),
    FOREIGN KEY(assignment_id,tenant_id,company_id,operation_id,reported_by)
        REFERENCES private.wls_monitor_assignments(id,tenant_id,company_id,operation_id,monitor_user_id),
    UNIQUE(operation_id,reported_by,request_id)
);
CREATE INDEX wls_monitor_report_timeline ON private.wls_monitor_reports(operation_id,observed_at DESC,published_at DESC,id DESC);
CREATE INDEX wls_monitor_latest_coordinate ON private.wls_monitor_reports(operation_id,observed_at DESC,published_at DESC,id DESC)
    WHERE lat IS NOT NULL;
ALTER TABLE private.wls_monitor_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_monitor_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.wls_monitor_assignments,private.wls_monitor_reports FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.wls_monitor_scope(t uuid,c uuid,supervise boolean) RETURNS boolean
LANGUAGE sql STABLE SET search_path='' AS $$
    SELECT COALESCE(auth.uid() IS NOT NULL
        AND private.delivery_headers()->>'x-rotero-scope'='company'
        AND private.delivery_company_ids()=ARRAY[c]
        AND public.tanda1_user_has_role(t,ARRAY['admin','operator'])
        AND CASE WHEN supervise
            THEN private.delivery_cap(t,'operations.read') AND private.delivery_cap(t,'tracking.manage')
            ELSE private.delivery_cap(t,'tracking.monitor') END,false)
$$;

-- Candidates are limited to active memberships and explicit monitoring grants
-- for the same company. Only supervisors can see the projected display name.
CREATE FUNCTION private.wls_monitor_candidates(t uuid,c uuid) RETURNS TABLE(user_id uuid,display_name text)
LANGUAGE sql STABLE SET search_path='' AS $$
    SELECT m.user_id,LEFT(COALESCE(NULLIF(btrim(u.raw_user_meta_data->>'full_name'),''),
        NULLIF(btrim(u.raw_user_meta_data->>'name'),''),'Usuario '||right(m.user_id::text,8)),100)
    FROM public.memberships m
    JOIN auth.users u ON u.id=m.user_id
    JOIN public.membership_company_access a
      ON a.tenant_id=m.tenant_id AND a.user_id=m.user_id AND a.company_id=c
    JOIN public.membership_company_capabilities g
      ON g.tenant_id=a.tenant_id AND g.user_id=a.user_id AND g.company_id=a.company_id
     AND g.capability_code='tracking.monitor'
    WHERE m.tenant_id=t AND m.role IN ('admin','operator')
      AND a.status='active' AND a.revoked_at IS NULL AND a.valid_from<=statement_timestamp()
      AND (a.valid_until IS NULL OR a.valid_until>statement_timestamp())
      AND g.status='active' AND g.revoked_at IS NULL AND g.valid_from<=statement_timestamp()
      AND (g.valid_until IS NULL OR g.valid_until>statement_timestamp())
$$;

CREATE FUNCTION public.rpc_wls_monitor_queue(p_tenant uuid,p_company uuid,p_query text DEFAULT '',p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE supervisor boolean:=private.wls_monitor_scope(p_tenant,p_company,true);
        search text:=lower(btrim(COALESCE(p_query,'')));
BEGIN
    IF NOT supervisor AND NOT private.wls_monitor_scope(p_tenant,p_company,false)
    THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 100000 OR char_length(search)>100
    THEN RETURN jsonb_build_object('error','invalid_filter'); END IF;
    RETURN (WITH page AS (
        SELECT o.id,o.reference_code,o.route_summary,o.status,a.id AS assignment_id
        FROM public.operations o
        LEFT JOIN private.wls_monitor_assignments a ON a.operation_id=o.id
          AND a.tenant_id=o.tenant_id AND a.company_id=o.company_id AND a.ended_at IS NULL
        WHERE o.tenant_id=p_tenant AND o.company_id=p_company AND o.company_classification_status='resolved'
          AND (o.status IN ('assigned','in_transit','delivered') OR a.id IS NOT NULL)
          AND (supervisor OR a.monitor_user_id=auth.uid())
          AND (search='' OR strpos(lower(o.reference_code),search)>0 OR strpos(lower(COALESCE(o.route_summary,'')),search)>0)
        ORDER BY o.reference_code,o.id LIMIT 31 OFFSET p_offset
    )
    SELECT jsonb_build_object('items',COALESCE((
        SELECT jsonb_agg(to_jsonb(x) ORDER BY x.reference_code,x.id)
        FROM (SELECT * FROM page ORDER BY reference_code,id LIMIT 30) x
    ),'[]'::jsonb),'has_more',count(*)>30) FROM page);
END $$;

CREATE FUNCTION public.rpc_wls_monitor_detail(p_tenant uuid,p_company uuid,p_operation uuid,p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE supervisor boolean:=private.wls_monitor_scope(p_tenant,p_company,true);
        monitor boolean:=private.wls_monitor_scope(p_tenant,p_company,false);
        op record; assignment record; history jsonb; last_location jsonb; eligible jsonb;
BEGIN
    IF NOT supervisor AND NOT monitor THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 100000 THEN RETURN jsonb_build_object('error','invalid_filter'); END IF;
    SELECT o.id,o.reference_code,o.route_summary,o.status,
      left(COALESCE(NULLIF(btrim(o.external_vehicle->>'reference'),''),
        NULLIF(btrim(o.external_vehicle->>'unit_code'),''),
        NULLIF(btrim(o.vehicle_ref),''),NULLIF(btrim(o.external_vehicle->>'plates'),'')),80) AS unit_reference
      INTO op FROM public.operations o
      WHERE o.id=p_operation AND o.tenant_id=p_tenant AND o.company_id=p_company AND o.company_classification_status='resolved';
    IF NOT FOUND THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    SELECT a.id,a.monitor_user_id INTO assignment FROM private.wls_monitor_assignments a
      WHERE a.operation_id=p_operation AND a.tenant_id=p_tenant AND a.company_id=p_company AND a.ended_at IS NULL;
    IF NOT supervisor AND assignment.monitor_user_id IS DISTINCT FROM auth.uid()
    THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    WITH page AS (
        SELECT r.id,r.observed_at,r.published_at,r.travel_state,r.source,r.location_text,r.note,r.lat,r.lng,r.accuracy_m,
          LEFT(COALESCE(NULLIF(btrim(u.raw_user_meta_data->>'full_name'),''),
            NULLIF(btrim(u.raw_user_meta_data->>'name'),''),'Usuario '||right(r.reported_by::text,8)),100) AS author
        FROM private.wls_monitor_reports r
        LEFT JOIN auth.users u ON u.id=r.reported_by
        WHERE r.operation_id=p_operation AND r.tenant_id=p_tenant AND r.company_id=p_company
        ORDER BY r.observed_at DESC,r.published_at DESC,r.id DESC LIMIT 31 OFFSET p_offset
    )
    SELECT jsonb_build_object('items',COALESCE((
        SELECT jsonb_agg(to_jsonb(q) ORDER BY q.observed_at DESC,q.published_at DESC,q.id DESC)
        FROM (SELECT * FROM page ORDER BY observed_at DESC,published_at DESC,id DESC LIMIT 30) q
    ),'[]'::jsonb),'has_more',count(*)>30) INTO history FROM page;
    SELECT to_jsonb(q) INTO last_location FROM (
        SELECT observed_at,location_text,source,lat,lng,accuracy_m
        FROM private.wls_monitor_reports r
        WHERE r.operation_id=p_operation AND r.tenant_id=p_tenant AND r.company_id=p_company AND r.lat IS NOT NULL
        ORDER BY observed_at DESC,published_at DESC,id DESC LIMIT 1
    ) q;
    IF supervisor AND op.status IN ('assigned','in_transit','delivered') THEN
        SELECT COALESCE(jsonb_agg(to_jsonb(q) ORDER BY q.display_name,q.user_id),'[]'::jsonb) INTO eligible
        FROM (SELECT * FROM private.wls_monitor_candidates(p_tenant,p_company)
            ORDER BY display_name,user_id LIMIT 200) q;
    END IF;
    RETURN jsonb_build_object('operation',to_jsonb(op),'history',history,'last_location',last_location,
      'can_publish',monitor AND assignment.monitor_user_id IS NOT DISTINCT FROM auth.uid() AND op.status IN ('assigned','in_transit','delivered'),
      'can_assign',supervisor AND op.status IN ('assigned','in_transit','delivered'),
      'assignment_id',assignment.id,'monitor_user_id',CASE WHEN supervisor THEN assignment.monitor_user_id END,
      'candidates',COALESCE(eligible,'[]'::jsonb));
END $$;

CREATE FUNCTION public.rpc_wls_monitor_assign(p_tenant uuid,p_company uuid,p_operation uuid,p_expected_assignment uuid,p_monitor uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE op_status text; previous record; next_id uuid;
BEGIN
    IF NOT private.wls_monitor_scope(p_tenant,p_company,true) THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    SELECT status INTO op_status FROM public.operations
      WHERE id=p_operation AND tenant_id=p_tenant AND company_id=p_company AND company_classification_status='resolved' FOR UPDATE;
    IF NOT FOUND OR NOT private.wls_monitor_scope(p_tenant,p_company,true) THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    IF op_status NOT IN ('assigned','in_transit','delivered') THEN RETURN jsonb_build_object('error','operation_inactive'); END IF;
    SELECT id,monitor_user_id INTO previous FROM private.wls_monitor_assignments
      WHERE operation_id=p_operation AND tenant_id=p_tenant AND company_id=p_company AND ended_at IS NULL;
    IF p_monitor IS NOT NULL AND NOT EXISTS(SELECT FROM private.wls_monitor_candidates(p_tenant,p_company) c WHERE c.user_id=p_monitor)
    THEN RETURN jsonb_build_object('error','ineligible_monitor'); END IF;
    IF previous.monitor_user_id IS NOT DISTINCT FROM p_monitor THEN RETURN jsonb_build_object('assignment_id',previous.id); END IF;
    IF previous.id IS DISTINCT FROM p_expected_assignment THEN RETURN jsonb_build_object('error','assignment_changed'); END IF;
    IF previous.id IS NOT NULL THEN
        UPDATE private.wls_monitor_assignments SET ended_by=auth.uid(),ended_at=clock_timestamp() WHERE id=previous.id;
    END IF;
    IF p_monitor IS NOT NULL THEN
        INSERT INTO private.wls_monitor_assignments(tenant_id,company_id,operation_id,monitor_user_id,assigned_by)
        VALUES(p_tenant,p_company,p_operation,p_monitor,auth.uid()) RETURNING id INTO next_id;
    END IF;
    RETURN jsonb_build_object('assignment_id',next_id);
END $$;

CREATE FUNCTION public.rpc_wls_monitor_publish(p_tenant uuid,p_company uuid,p_operation uuid,p_assignment uuid,p_request uuid,
    p_observed_at timestamptz,p_travel_state text,p_source text,p_location text,p_note text,
    p_lat double precision,p_lng double precision,p_accuracy_m double precision)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE op_status text; actual_assignment uuid; report private.wls_monitor_reports%ROWTYPE; report_id uuid;
        location text:=NULLIF(btrim(COALESCE(p_location,'')),''); notes text:=NULLIF(btrim(COALESCE(p_note,'')),'');
BEGIN
    IF NOT private.wls_monitor_scope(p_tenant,p_company,false) THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    SELECT status INTO op_status FROM public.operations
      WHERE id=p_operation AND tenant_id=p_tenant AND company_id=p_company AND company_classification_status='resolved' FOR UPDATE;
    IF NOT FOUND OR NOT private.wls_monitor_scope(p_tenant,p_company,false)
    THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    SELECT id INTO actual_assignment FROM private.wls_monitor_assignments
      WHERE tenant_id=p_tenant AND company_id=p_company AND operation_id=p_operation AND monitor_user_id=auth.uid() AND ended_at IS NULL;
    IF actual_assignment IS NULL THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    IF actual_assignment IS DISTINCT FROM p_assignment THEN RETURN jsonb_build_object('error','assignment_changed'); END IF;
    IF p_request IS NULL OR p_observed_at IS NULL OR NOT isfinite(p_observed_at)
        OR p_observed_at>clock_timestamp()+interval '5 minutes'
        OR p_travel_state IS NULL OR p_travel_state NOT IN ('in_transit','stopped','waiting','loading','unloading','arrived','delivery_reported','incident')
        OR p_source IS NULL OR p_source NOT IN ('provider_gps','reported','manual')
        OR char_length(location)>160 OR char_length(notes)>1000
        OR (location IS NULL AND p_lat IS NULL) OR ((p_lat IS NULL)<>(p_lng IS NULL))
        OR (p_lat IS NOT NULL AND (p_lat NOT BETWEEN -90 AND 90 OR p_lng NOT BETWEEN -180 AND 180))
        OR (p_accuracy_m IS NOT NULL AND (p_source<>'provider_gps' OR p_lat IS NULL OR p_accuracy_m<=0 OR p_accuracy_m>100000))
    THEN RETURN jsonb_build_object('error','invalid_report'); END IF;
    SELECT * INTO report FROM private.wls_monitor_reports WHERE tenant_id=p_tenant AND company_id=p_company
        AND operation_id=p_operation AND reported_by=auth.uid() AND request_id=p_request;
    IF FOUND THEN
        IF (report.assignment_id,report.observed_at,report.travel_state,report.source,report.location_text,
              report.note,report.lat,report.lng,report.accuracy_m)
            IS DISTINCT FROM (p_assignment,p_observed_at,p_travel_state,p_source,location,notes,p_lat,p_lng,p_accuracy_m)
        THEN RETURN jsonb_build_object('error','request_conflict'); END IF;
        RETURN jsonb_build_object('id',report.id,'duplicate',true);
    END IF;
    IF op_status NOT IN ('assigned','in_transit','delivered') THEN RETURN jsonb_build_object('error','operation_inactive'); END IF;
    INSERT INTO private.wls_monitor_reports(assignment_id,tenant_id,company_id,operation_id,reported_by,request_id,
        observed_at,travel_state,source,location_text,note,lat,lng,accuracy_m)
    VALUES (actual_assignment,p_tenant,p_company,p_operation,auth.uid(),p_request,p_observed_at,p_travel_state,p_source,
        location,notes,p_lat,p_lng,p_accuracy_m) RETURNING id INTO report_id;
    RETURN jsonb_build_object('id',report_id,'duplicate',false);
END $$;

REVOKE ALL ON FUNCTION private.wls_monitor_scope(uuid,uuid,boolean),private.wls_monitor_candidates(uuid,uuid)
    FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.rpc_wls_monitor_queue(uuid,uuid,text,integer),
    public.rpc_wls_monitor_detail(uuid,uuid,uuid,integer),public.rpc_wls_monitor_assign(uuid,uuid,uuid,uuid,uuid),
    public.rpc_wls_monitor_publish(uuid,uuid,uuid,uuid,uuid,timestamptz,text,text,text,text,double precision,double precision,double precision)
    FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_wls_monitor_queue(uuid,uuid,text,integer),
    public.rpc_wls_monitor_detail(uuid,uuid,uuid,integer),public.rpc_wls_monitor_assign(uuid,uuid,uuid,uuid,uuid),
    public.rpc_wls_monitor_publish(uuid,uuid,uuid,uuid,uuid,timestamptz,text,text,text,text,double precision,double precision,double precision)
    TO authenticated;

COMMIT;
