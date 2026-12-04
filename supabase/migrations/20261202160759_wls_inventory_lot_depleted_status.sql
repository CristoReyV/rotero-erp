BEGIN;

LOCK TABLE public.inventory_lots IN ACCESS EXCLUSIVE MODE;

DO $check$
DECLARE
    observed text;
    validated boolean;
    no_inherit boolean;
    variants text[];
BEGIN
    SELECT pg_catalog.pg_get_constraintdef(c.oid), c.convalidated, c.connoinherit
      INTO observed, validated, no_inherit
      FROM pg_catalog.pg_constraint AS c
     WHERE c.conrelid = 'public.inventory_lots'::regclass
       AND c.conname = 'inventory_lots_status_check'
       AND c.contype = 'c';

    SELECT pg_catalog.array_agg(DISTINCT source_variant ORDER BY source_variant)
      INTO variants
      FROM private.c02_contracts;

    -- Staging has variant B. A clean replay from Git has variant A and already
    -- admits depleted. Each known variant must retain its reviewed definition.
    IF NOT COALESCE(validated AND NOT no_inherit AND (
        (variants = ARRAY['B'] AND observed =
            'CHECK ((status = ANY (ARRAY[''available''::text, ''reserved''::text, ''damaged''::text, ''blocked''::text])))')
        OR (variants = ARRAY['A'] AND observed =
            'CHECK ((status = ANY (ARRAY[''available''::text, ''blocked''::text, ''depleted''::text])))')
    ), FALSE) THEN
        RAISE EXCEPTION 'inventory_lots_status_check differs from its reviewed definition';
    END IF;
END
$check$;

ALTER TABLE public.inventory_lots
    DROP CONSTRAINT inventory_lots_status_check,
    ADD CONSTRAINT inventory_lots_status_check
        CHECK (status IN ('available', 'reserved', 'damaged', 'blocked', 'depleted'));

COMMIT;
