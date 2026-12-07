-- Area restrictions intersect existing per-company grants. This migration provisions no identities.
BEGIN;

CREATE TABLE private.wls_user_areas (
    tenant_id uuid NOT NULL,
    user_id uuid NOT NULL,
    area text NOT NULL CHECK (area IN ('direction','partners','monitoring','supervision','traffic','treasury','billing','quotes')),
    PRIMARY KEY (tenant_id,user_id),
    FOREIGN KEY (user_id,tenant_id) REFERENCES public.memberships(user_id,tenant_id) ON DELETE CASCADE
);

SET LOCAL ROLE rotero_company_access_owner;
GRANT REFERENCES ON public.companies TO postgres;
RESET ROLE;

CREATE TABLE private.wls_company_partners (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    company_id uuid NOT NULL,
    customer_id uuid REFERENCES public.customers(id),
    provider_id uuid REFERENCES public.logistics_providers(id),
    contacts jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(contacts)='array'),
    notes text,
    follow_up text,
    revision bigint NOT NULL DEFAULT 0 CHECK (revision>=0),
    FOREIGN KEY (tenant_id,company_id) REFERENCES public.companies(tenant_id,id),
    CHECK (num_nonnulls(customer_id,provider_id)=1),
    UNIQUE (tenant_id,company_id,customer_id),
    UNIQUE (tenant_id,company_id,provider_id)
);

SET LOCAL ROLE rotero_company_access_owner;
REVOKE REFERENCES ON public.companies FROM postgres;
RESET ROLE;

CREATE TABLE private.wls_partner_changes (
    partner_id uuid NOT NULL REFERENCES private.wls_company_partners(id),
    revision bigint NOT NULL,
    actor_id uuid NOT NULL,
    changed_at timestamptz NOT NULL DEFAULT statement_timestamp(),
    fields text[] NOT NULL CHECK (cardinality(fields)>0),
    PRIMARY KEY (partner_id,revision)
);

ALTER TABLE private.wls_user_areas ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_company_partners ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.wls_partner_changes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.wls_user_areas,private.wls_company_partners,private.wls_partner_changes
    FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER wls_partner_changes_immutable BEFORE UPDATE OR DELETE ON private.wls_partner_changes
    FOR EACH ROW EXECUTE FUNCTION private.delivery_immutable_evidence();

CREATE FUNCTION private.wls_validate_company_partner() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
    IF TG_OP='UPDATE' AND (NEW.tenant_id,NEW.company_id,NEW.customer_id,NEW.provider_id)
        IS DISTINCT FROM (OLD.tenant_id,OLD.company_id,OLD.customer_id,OLD.provider_id) THEN
        RAISE EXCEPTION 'partner_scope_immutable';
    END IF;
    IF (NEW.customer_id IS NOT NULL AND NOT EXISTS (
        SELECT FROM public.customers WHERE id=NEW.customer_id AND tenant_id=NEW.tenant_id
    )) OR (NEW.provider_id IS NOT NULL AND NOT EXISTS (
        SELECT FROM public.logistics_providers WHERE id=NEW.provider_id AND tenant_id=NEW.tenant_id
    )) THEN RAISE EXCEPTION 'partner_tenant_mismatch'; END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER wls_company_partner_scope
BEFORE INSERT OR UPDATE OF tenant_id,company_id,customer_id,provider_id ON private.wls_company_partners
FOR EACH ROW EXECUTE FUNCTION private.wls_validate_company_partner();

CREATE FUNCTION private.wls_current_area(p_tenant uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
    SELECT CASE WHEN a.area='direction' AND m.role<>'admin' THEN 'restricted' ELSE a.area END FROM private.wls_user_areas a JOIN public.memberships m
        ON (m.user_id,m.tenant_id)=(a.user_id,a.tenant_id)
    WHERE a.tenant_id=p_tenant AND a.user_id=auth.uid()
      AND m.role IN ('admin','finance','operator')
$$;

CREATE FUNCTION private.wls_area_allows(p_tenant uuid,p_cap text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
    SELECT CASE private.wls_current_area(p_tenant)
      WHEN 'restricted' THEN false
      WHEN 'partners' THEN p_cap IN ('partners.read','partners.write')
      WHEN 'monitoring' THEN p_cap='tracking.monitor'
      WHEN 'supervision' THEN p_cap IN ('tracking.manage','operations.read')
      WHEN 'traffic' THEN p_cap IN ('operations.read','operations.capture','operations.plan','operations.assign',
        'operations.edit','operations.evidence.write','operations.status','operations.transition','operations.deliver','operations.incidents','operations.close',
        'documents.upload','documents.manage','tracking.manage','export.operational')
      WHEN 'treasury' THEN p_cap IN ('receivables.read','receivables.collect','export.receivables')
      WHEN 'billing' THEN p_cap IN ('billing.document.read','billing.draft','billing.multifolio.link',
        'fiscal.prepare','fiscal.read','fiscal.payment')
      WHEN 'quotes' THEN p_cap IN ('pipeline.read','pipeline.write','pipeline.approve','operations.capture')
      ELSE true END
$$;
REVOKE ALL ON FUNCTION private.wls_validate_company_partner(),private.wls_current_area(uuid),
    private.wls_area_allows(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.wls_area_allows(uuid,text) TO rotero_company_access_owner;

GRANT CREATE ON SCHEMA private TO rotero_company_access_owner;
SET LOCAL ROLE rotero_company_access_owner;
DO $$
DECLARE rule text; definition text;
BEGIN
    SELECT pg_get_expr(conbin,conrelid) INTO STRICT rule FROM pg_constraint
    WHERE conrelid='public.membership_company_capabilities'::regclass
      AND conname='membership_company_capabilities_capability_code_check';
    IF strpos(rule,'partners.read')<>0 THEN RAISE EXCEPTION 'partner capability already exists'; END IF;
    ALTER TABLE public.membership_company_capabilities DROP CONSTRAINT membership_company_capabilities_capability_code_check;
    EXECUTE format('ALTER TABLE public.membership_company_capabilities ADD CONSTRAINT membership_company_capabilities_capability_code_check CHECK ((%s) OR capability_code IN (''partners.read'',''partners.write''))',rule);

    SELECT pg_get_functiondef('private.multi05_has_company_capability(uuid,uuid,text)'::regprocedure) INTO STRICT definition;
    IF strpos(definition,'AND c.user_id=actor.user_id AND c.capability_code=p_capability_code')=0 THEN
        RAISE EXCEPTION 'unreviewed company permission';
    END IF;
    EXECUTE replace(definition,'AND c.user_id=actor.user_id AND c.capability_code=p_capability_code',
        'AND c.user_id=actor.user_id AND c.capability_code=p_capability_code AND private.wls_area_allows(p_tenant_id,p_capability_code)');
END $$;
RESET ROLE;
REVOKE CREATE ON SCHEMA private FROM rotero_company_access_owner;

-- Reconciles only independently reviewed parts of existing contracts.
DO $$
DECLARE definition text; signature regprocedure;
BEGIN
    SELECT pg_get_functiondef('public.rpc_delivery_context(uuid)'::regprocedure) INTO STRICT definition;
    IF strpos(definition,'''operations.read'',''operations.capture''')=0 OR
       strpos(definition,'''cutover_required''')=0 THEN RAISE EXCEPTION 'unreviewed company context'; END IF;
    definition:=replace(definition,'''operations.read'',''operations.capture''',
        '''partners.read'',''partners.write'',''operations.read'',''operations.capture''');
    definition:=replace(definition,'''cutover_required''', '''area'',private.wls_current_area(p_tenant_id),''cutover_required''');
    EXECUTE definition;

    FOREACH signature IN ARRAY ARRAY['public.rpc_wls_module_list(uuid,uuid,text,text,integer)'::regprocedure,
        'public.rpc_wls_module_action(uuid,uuid,text,text,uuid,uuid,jsonb)'::regprocedure] LOOP
        SELECT pg_get_functiondef(signature) INTO STRICT definition;
        IF strpos(definition,'p_module IN (''commercial'',''claims'')')=0 THEN RAISE EXCEPTION 'unreviewed commercial contract'; END IF;
        definition:=replace(definition,'p_module IN (''commercial'',''claims'')','p_module=''claims''');
        IF signature='public.rpc_wls_module_list(uuid,uuid,text,text,integer)'::regprocedure THEN
            IF strpos(definition,'SELECT id,display_name AS label FROM public.customers WHERE tenant_id=p_tenant_id')=0 THEN
                RAISE EXCEPTION 'unreviewed commercial customer choices';
            END IF;
            definition:=replace(definition,'SELECT id,display_name AS label FROM public.customers WHERE tenant_id=p_tenant_id',
                'SELECT c.id,c.display_name AS label FROM public.customers c WHERE c.tenant_id=p_tenant_id AND (private.wls_current_area(p_tenant_id) IS DISTINCT FROM ''quotes'' OR EXISTS(SELECT FROM private.wls_company_partners p WHERE (p.tenant_id,p.company_id,p.customer_id)=(p_tenant_id,p_company_id,c.id)))');
        ELSE
            IF strpos(definition,'SELECT FROM public.customers c WHERE c.id=parent_id AND c.tenant_id=p_tenant_id')=0 THEN
                RAISE EXCEPTION 'unreviewed commercial customer binding';
            END IF;
            definition:=replace(definition,'SELECT FROM public.customers c WHERE c.id=parent_id AND c.tenant_id=p_tenant_id',
                'SELECT FROM public.customers c WHERE c.id=parent_id AND c.tenant_id=p_tenant_id AND (private.wls_current_area(p_tenant_id) IS DISTINCT FROM ''quotes'' OR EXISTS(SELECT FROM private.wls_company_partners p WHERE (p.tenant_id,p.company_id,p.customer_id)=(p_tenant_id,p_company_id,c.id)))');
        END IF;
        EXECUTE definition;
    END LOOP;
END $$;

-- Quote review can start before an amount is known. Priced actions keep their explicit financial gates.
DO $$
DECLARE signature regprocedure; definition text;
BEGIN
    FOREACH signature IN ARRAY ARRAY['private.delivery_core_5419addff5df84ddcc19(uuid)'::regprocedure,
        'private.delivery_core_5b3b70c72577d93537bf(uuid,text)'::regprocedure] LOOP
        SELECT pg_get_functiondef(signature) INTO STRICT definition;
        IF strpos(definition,'OR v_deal.value IS NULL')>0 THEN
            EXECUTE replace(definition,'OR v_deal.value IS NULL',
                'OR (v_deal.value IS NULL AND private.wls_current_area(v_deal.tenant_id) IS DISTINCT FROM ''quotes'')');
        ELSIF strpos(definition,'''missing_commercial_data''')=0 THEN
            RAISE EXCEPTION 'unreviewed quote review workflow';
        END IF;
    END LOOP;
END $$;

GRANT CREATE ON SCHEMA public TO rotero_delivery_capture_owner;
GRANT EXECUTE ON FUNCTION private.wls_current_area(uuid) TO rotero_delivery_capture_owner;
SET LOCAL ROLE rotero_delivery_capture_owner;
DO $$
DECLARE definition text;
BEGIN
    SELECT pg_get_functiondef('public.rpc_delivery_create_operation(uuid,text,text,text,text)'::regprocedure)
      INTO STRICT definition;
    IF strpos(definition,'private.delivery_cap(p_tenant_id,''operations.capture'')')=0 THEN RAISE EXCEPTION 'unreviewed operation capture'; END IF;
    EXECUTE replace(definition,'private.delivery_cap(p_tenant_id,''operations.capture'')',
      '(private.wls_current_area(p_tenant_id) IS DISTINCT FROM ''quotes'' AND private.delivery_cap(p_tenant_id,''operations.capture''))');
END $$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM rotero_delivery_capture_owner;

CREATE FUNCTION private.wls_margin_percent(p_cost numeric,p_price numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
    SELECT (p_price-p_cost)*100 / nullif(p_price,0)
$$;
REVOKE ALL ON FUNCTION private.wls_margin_percent(numeric,numeric) FROM PUBLIC,anon,authenticated,service_role;

DO $$
DECLARE definition text;
    workflow_marker text:='jsonb_build_object(''workflow_revision'',o.workflow_revision';
BEGIN
    SELECT pg_get_functiondef('public.rpc_delivery_operation_workflow(uuid,uuid)'::regprocedure) INTO STRICT definition;
    IF strpos(definition,workflow_marker)=0 THEN RAISE EXCEPTION 'unreviewed operation workflow'; END IF;
    EXECUTE replace(definition,workflow_marker,
        'jsonb_build_object(''operating_margin_percent'',private.wls_margin_percent(o.provider_cost_amount,o.customer_price_amount),''workflow_revision'',o.workflow_revision');
END $$;

DO $$
DECLARE definition text;
    detail_marker text:='jsonb_build_object(''operation'',to_jsonb(op),''history''';
    candidate_marker text:='AND g.capability_code=''tracking.monitor''';
BEGIN
    SELECT pg_get_functiondef('public.rpc_wls_monitor_detail(uuid,uuid,uuid,integer)'::regprocedure) INTO STRICT definition;
    IF strpos(definition,detail_marker)=0 THEN RAISE EXCEPTION 'unreviewed monitoring detail'; END IF;
    EXECUTE replace(definition,detail_marker,
        'jsonb_build_object(''operation'',to_jsonb(op),''operating_margin_percent'',(SELECT private.wls_margin_percent(o.provider_cost_amount,o.customer_price_amount) FROM public.operations o WHERE (o.id,o.tenant_id,o.company_id)=(p_operation,p_tenant,p_company)),''history''');

    SELECT pg_get_functiondef('private.wls_monitor_candidates(uuid,uuid)'::regprocedure) INTO STRICT definition;
    IF strpos(definition,candidate_marker)=0 THEN RAISE EXCEPTION 'unreviewed monitoring candidates'; END IF;
    EXECUTE replace(definition,candidate_marker, candidate_marker ||
        ' AND NOT EXISTS(SELECT FROM private.wls_user_areas a2 WHERE (a2.tenant_id,a2.user_id)=(m.tenant_id,m.user_id) AND (a2.area NOT IN (''monitoring'',''direction'') OR (a2.area=''direction'' AND m.role<>''admin'')))');
END $$;

CREATE FUNCTION private.wls_partner_scope(p_tenant uuid,p_company uuid,p_cap text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
    SELECT coalesce(private.delivery_headers()->>'x-rotero-scope'='company'
        AND private.delivery_company_ids()=ARRAY[p_company]
        AND private.delivery_cap(p_tenant,p_cap),false)
$$;
REVOKE ALL ON FUNCTION private.wls_partner_scope(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.rpc_wls_partner_list(p_tenant uuid,p_company uuid,p_search text DEFAULT '',p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE result jsonb;
BEGIN
    IF NOT private.wls_partner_scope(p_tenant,p_company,'partners.read') THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    IF p_offset IS NULL OR p_offset<0 OR p_search IS NULL OR length(p_search)>100 THEN
        RETURN jsonb_build_object('error','invalid_filters');
    END IF;
    SELECT coalesce(jsonb_agg(to_jsonb(entries) ORDER BY entries.label,entries.id),'[]'::jsonb) INTO result
    FROM (
        SELECT p.id,coalesce(c.display_name,v.display_name) AS label,CASE WHEN c.id IS NULL THEN 'provider' ELSE 'customer' END AS kind
        FROM private.wls_company_partners p
        LEFT JOIN public.customers c ON (c.tenant_id,c.id)=(p.tenant_id,p.customer_id)
        LEFT JOIN public.logistics_providers v ON (v.tenant_id,v.id)=(p.tenant_id,p.provider_id)
        WHERE p.tenant_id=p_tenant AND p.company_id=p_company
          AND (btrim(p_search)='' OR strpos(lower(coalesce(c.display_name,v.display_name)),lower(btrim(p_search)))>0)
        ORDER BY label,p.id LIMIT 51 OFFSET p_offset
    ) entries;
    RETURN jsonb_build_object('rows',result-50,'has_more',jsonb_array_length(result)>50);
END $$;

CREATE FUNCTION public.rpc_wls_partner_detail(p_tenant uuid,p_company uuid,p_partner uuid,p_history_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE partner private.wls_company_partners; label text; history jsonb;
BEGIN
    IF NOT private.wls_partner_scope(p_tenant,p_company,'partners.read') THEN RETURN jsonb_build_object('error','unauthorized'); END IF;
    IF p_history_offset IS NULL OR p_history_offset<0 THEN RETURN jsonb_build_object('error','invalid_filters'); END IF;
    SELECT * INTO partner FROM private.wls_company_partners p
    WHERE (p.tenant_id,p.company_id,p.id)=(p_tenant,p_company,p_partner);
    IF NOT FOUND THEN RETURN jsonb_build_object('error','not_found'); END IF;
    IF partner.customer_id IS NOT NULL THEN
        SELECT display_name INTO label FROM public.customers WHERE tenant_id=p_tenant AND id=partner.customer_id;
    ELSE
        SELECT display_name INTO label FROM public.logistics_providers WHERE tenant_id=p_tenant AND id=partner.provider_id;
    END IF;
    SELECT coalesce(jsonb_agg(to_jsonb(h) ORDER BY h.revision DESC),'[]'::jsonb) INTO history
    FROM (
        SELECT e.revision,e.changed_at,e.fields,e.actor_id,split_part(u.email,'@',1) AS actor
        FROM private.wls_partner_changes e LEFT JOIN auth.users u ON u.id=e.actor_id
        WHERE e.partner_id=partner.id ORDER BY e.revision DESC LIMIT 51 OFFSET p_history_offset
    ) h;
    RETURN jsonb_build_object('label',label,'revision',partner.revision,'contacts',partner.contacts,
        'notes',partner.notes,'follow_up',partner.follow_up,'history',history-50,'history_more',jsonb_array_length(history)>50,
        'margins',coalesce((
            SELECT jsonb_agg(to_jsonb(o) ORDER BY o.created_at DESC,o.reference_code) FROM (
                SELECT x.reference_code,x.created_at,private.wls_margin_percent(x.provider_cost_amount,x.customer_price_amount) AS percentage
                FROM public.operations x WHERE (x.tenant_id,x.company_id)=(p_tenant,p_company)
                 AND x.company_classification_status='resolved'
                 AND (x.customer_id=partner.customer_id OR x.provider_id=partner.provider_id)
                ORDER BY x.created_at DESC,x.reference_code LIMIT 20
            ) o
        ),'[]'::jsonb));
END $$;

CREATE FUNCTION public.rpc_wls_partner_update(p_tenant uuid,p_company uuid,p_partner uuid,p_revision bigint,p_patch jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE partner private.wls_company_partners; next_contacts jsonb; next_notes text; next_follow_up text; fields text[];
BEGIN
    IF NOT private.wls_partner_scope(p_tenant,p_company,'partners.read') OR
       NOT private.wls_partner_scope(p_tenant,p_company,'partners.write') OR auth.uid() IS NULL THEN
        RETURN jsonb_build_object('error','unauthorized');
    END IF;
    IF p_revision IS NULL OR p_patch IS NULL OR jsonb_typeof(p_patch)<>'object' OR octet_length(p_patch::text)>48000 THEN
        RETURN jsonb_build_object('error','invalid_payload');
    END IF;
    IF p_patch - ARRAY['contacts','notes','follow_up'] <> '{}' OR
       (p_patch?'notes' AND jsonb_typeof(p_patch->'notes') NOT IN ('string','null')) OR
       (p_patch?'follow_up' AND jsonb_typeof(p_patch->'follow_up') NOT IN ('string','null')) OR
       length(coalesce(p_patch->>'notes',''))>4000 OR length(coalesce(p_patch->>'follow_up',''))>4000 THEN
        RETURN jsonb_build_object('error','invalid_payload');
    END IF;
    IF p_patch?'contacts' THEN
        IF jsonb_typeof(p_patch->'contacts')<>'array' OR jsonb_array_length(p_patch->'contacts')>30 THEN
            RETURN jsonb_build_object('error','invalid_contacts');
        END IF;
        IF EXISTS (SELECT FROM jsonb_array_elements(p_patch->'contacts') c
            WHERE jsonb_typeof(c)<>'object' OR c - ARRAY['name','email','phone'] <> '{}' OR
              jsonb_typeof(c->'name') IS DISTINCT FROM 'string' OR length(btrim(c->>'name')) NOT BETWEEN 1 AND 160 OR
              (c?'email' AND jsonb_typeof(c->'email') NOT IN ('string','null')) OR
              (c?'phone' AND jsonb_typeof(c->'phone') NOT IN ('string','null')) OR
              length(coalesce(c->>'email',''))>254 OR length(coalesce(c->>'phone',''))>60) THEN
            RETURN jsonb_build_object('error','invalid_contacts');
        END IF;
    END IF;

    SELECT * INTO partner FROM private.wls_company_partners p
        WHERE (p.tenant_id,p.company_id,p.id)=(p_tenant,p_company,p_partner) FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('error','not_found'); END IF;
    IF p_revision<>partner.revision THEN RETURN jsonb_build_object('error','revision_conflict'); END IF;
    next_contacts:=coalesce(p_patch->'contacts',partner.contacts);
    next_notes:=CASE WHEN p_patch?'notes' THEN nullif(btrim(p_patch->>'notes'),'') ELSE partner.notes END;
    next_follow_up:=CASE WHEN p_patch?'follow_up' THEN nullif(btrim(p_patch->>'follow_up'),'') ELSE partner.follow_up END;
    fields:=array_remove(ARRAY[
        CASE WHEN next_contacts IS DISTINCT FROM partner.contacts THEN 'contacts' END,
        CASE WHEN next_notes IS DISTINCT FROM partner.notes THEN 'notes' END,
        CASE WHEN next_follow_up IS DISTINCT FROM partner.follow_up THEN 'follow_up' END
    ],NULL);
    IF cardinality(fields)=0 THEN RETURN jsonb_build_object('revision',partner.revision); END IF;
    UPDATE private.wls_company_partners SET contacts=next_contacts,notes=next_notes,
        follow_up=next_follow_up,revision=revision+1 WHERE id=partner.id;
    INSERT INTO private.wls_partner_changes (partner_id,revision,actor_id,fields)
        VALUES (partner.id,partner.revision+1,auth.uid(),fields);
    RETURN jsonb_build_object('revision',partner.revision+1);
END $$;

REVOKE ALL ON FUNCTION public.rpc_wls_partner_list(uuid,uuid,text,integer),
    public.rpc_wls_partner_detail(uuid,uuid,uuid,integer),public.rpc_wls_partner_update(uuid,uuid,uuid,bigint,jsonb)
    FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_wls_partner_list(uuid,uuid,text,integer),
    public.rpc_wls_partner_detail(uuid,uuid,uuid,integer),public.rpc_wls_partner_update(uuid,uuid,uuid,bigint,jsonb)
    TO authenticated;

-- Fiscal data for this workspace is separate from treasury.
CREATE FUNCTION public.rpc_wls_billing_workspace(p_tenant uuid,p_company uuid,p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE documents jsonb; payments jsonb:='[]'::jsonb;
    payment_access boolean;
BEGIN
    IF NOT private.wls_partner_scope(p_tenant,p_company,'billing.document.read')
        OR NOT public.tanda1_user_has_role(p_tenant,ARRAY['admin','finance']) THEN
        RETURN jsonb_build_object('error','unauthorized');
    END IF;
    IF p_offset IS NULL OR p_offset<0 THEN RETURN jsonb_build_object('error','invalid_filters'); END IF;
    payment_access:=private.wls_partner_scope(p_tenant,p_company,'fiscal.payment');
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC,x.id),'[]'::jsonb) INTO documents
    FROM (SELECT d.id,d.serie,d.folio,d.uuid,d.receptor_name,d.rfc_receptor,d.rfc_emisor,
            d.status,d.fiscal_status,d.issued_at,d.currency,d.total,d.created_at
        FROM public.billing_cfdis d
        WHERE (d.tenant_id,d.company_id)=(p_tenant,p_company)
          AND d.company_classification_status='resolved'
          AND private.delivery_root_company(p_tenant,'billing_cfdi',d.id)=p_company
          AND (d.operation_id IS NULL OR private.delivery_root_company(p_tenant,'operation',d.operation_id)=p_company)
          AND NOT private.fiscal02_is_lab_entity('cfdi',d.id)
        ORDER BY d.created_at DESC,d.id LIMIT 51 OFFSET p_offset
    ) x;
    IF payment_access THEN
        SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.payment_date DESC,x.id),'[]'::jsonb) INTO payments
        FROM (SELECT p.id,i.reference AS factura,p.payment_date,p.currency,p.amount,p.status
            FROM public.billing_payment_complements p JOIN public.finance_invoices i
                ON (i.tenant_id,i.id)=(p.tenant_id,p.finance_invoice_id)
            WHERE (i.tenant_id,i.company_id)=(p_tenant,p_company) AND i.direction='ar' AND i.payroll_period_id IS NULL
              AND private.delivery_entity_allowed(p_tenant,'invoice',i.id)
              AND private.delivery_entity_allowed(p_tenant,'complement',p.id)
              AND NOT private.fiscal02_is_lab_entity('invoice',i.id)
            ORDER BY p.payment_date DESC,p.id LIMIT 51 OFFSET p_offset
        ) x;
    END IF;
    RETURN jsonb_build_object('documents',documents-50,'complements',payments-50,'complements_allowed',payment_access,
        'has_more',jsonb_array_length(documents)>50 OR jsonb_array_length(payments)>50);
END $$;
REVOKE ALL ON FUNCTION public.rpc_wls_billing_workspace(uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rpc_wls_billing_workspace(uuid,uuid,integer) TO authenticated;


NOTIFY pgrst, 'reload schema';
COMMIT;
