import assert from 'node:assert/strict';
import test from 'node:test';

test('production Edge entry point stays closed by default and rejects staging configuration', async () => {
    const env = new Map<string, string>();
    let handler: ((request: Request) => Promise<Response> | Response) | undefined;
    const globals = globalThis as unknown as Record<string, unknown>;
    const previous = globals.Deno;
    globals.Deno = {
        env: { get: (name: string) => env.get(name) },
        serve: (callback: typeof handler) => { handler = callback; },
    };
    try {
        await import('./index.ts');
        assert.ok(handler);
        let received = await handler(new Request('https://synthetic.invalid/fiscal-production'));
        assert.equal(received.status, 503);
        assert.deepEqual(await received.json(), { error: 'fiscal_production_disabled' });
        env.set('FACTURAMA_PRODUCTION_ENABLED', 'true');
        env.set('SUPABASE_URL', 'https://mxpmgihuheagrcowwbia.supabase.co');
        env.set('FACTURAMA_PRODUCTION_PROJECT_URL', 'https://mxpmgihuheagrcowwbia.supabase.co');
        env.set('FACTURAMA_PRODUCTION_APP_ORIGIN', 'https://qa.example.test');
        env.set('SUPABASE_ANON_KEY', 'synthetic');
        env.set('SUPABASE_SERVICE_ROLE_KEY', 'synthetic');
        received = await handler(new Request('https://synthetic.invalid/fiscal-production'));
        assert.equal(received.status, 503);
    } finally {
        if (previous === undefined) delete globals.Deno;
        else globals.Deno = previous;
    }
});
