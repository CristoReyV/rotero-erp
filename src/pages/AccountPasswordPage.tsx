import { useEffect, useRef, useState, type FormEvent } from 'react';
import { Link } from 'react-router-dom';
import { createAccountActivationClient, supabase } from '@/lib/supabase';
import { readInviteHash, validateNewPassword } from '@/services/accountPassword';

export default function AccountPasswordPage({ activation = false }: { activation?: boolean }) {
    const [usableLink] = useState(() => activation && Boolean(readInviteHash(window.location.hash)));
    const inviteHash = useRef(activation ? readInviteHash(window.location.hash) : null);
    const inviteClient = useRef<ReturnType<typeof createAccountActivationClient> | null>(null);
    const busy = useRef(false);
    const [password, setPassword] = useState('');
    const [confirmation, setConfirmation] = useState('');
    const [nonce, setNonce] = useState('');
    const [needsNonce, setNeedsNonce] = useState(false);
    const [notice, setNotice] = useState('');
    const [error, setError] = useState('');
    const [pending, setPending] = useState(false);
    const [done, setDone] = useState(false);

    useEffect(() => {
        if (activation && window.location.hash) {
            const { pathname, search } = window.location;
            window.history.replaceState(window.history.state, '', pathname + search);
        }
        if (!activation) return;
        const openNewInvitation = () => {
            // Browsers can open a second invitation by changing only the fragment.
            if (window.location.hash) window.location.reload();
        };
        window.addEventListener('hashchange', openNewInvitation);
        return () => window.removeEventListener('hashchange', openNewInvitation);
    }, [activation]);

    const submit = async (event: FormEvent<HTMLFormElement>) => {
        event.preventDefault();
        if (busy.current || done) return;
        setNotice('');
        const problem = validateNewPassword(password, confirmation);
        if (problem) { setError(problem); return; }
        if (!activation && needsNonce && !nonce.trim()) {
            setError('Ingresa el código de confirmación.');
            return;
        }
        busy.current = true;
        setPending(true);
        setError('');
        try {
            if (activation && !inviteClient.current) {
                if (!inviteHash.current) {
                    setError('Este enlace no está disponible. Solicita uno nuevo a Informática.');
                    return;
                }
                const client = createAccountActivationClient();
                const { data, error: inviteError } = await client.auth.verifyOtp({
                    type: 'invite',
                    token_hash: inviteHash.current,
                });
                if (inviteError || !data.session || !data.user) {
                    if (inviteError?.code === 'otp_expired') {
                        inviteHash.current = null;
                    }
                    setError('No fue posible verificar la invitación. Reintenta o solicita un enlace nuevo.');
                    return;
                }
                inviteHash.current = null;
                inviteClient.current = client;
            }

            const client = activation ? inviteClient.current : supabase;
            if (!client) return;
            const { error: changeError } = await client.auth.updateUser({
                password,
                ...(!activation && needsNonce ? { nonce: nonce.trim() } : {}),
            });
            if (changeError) {
                if (!activation && (changeError.code === 'reauthentication_needed'
                    || changeError.code === 'reauthentication_not_valid')) {
                    setNeedsNonce(true);
                    setNonce('');
                    setError('Solicita un código de confirmación para guardar el cambio.');
                } else if (changeError.code === 'weak_password') {
                    setError('La contraseña no cumple los requisitos. Elige otra más segura.');
                } else if (changeError.code === 'same_password') {
                    setError('Elige una contraseña distinta de la actual.');
                } else {
                    setError('No se pudo cambiar la contraseña. Verifica tu acceso y reintenta.');
                }
                return;
            }

            setPassword('');
            setConfirmation('');
            setNonce('');
            setDone(true);
            if (activation) {
                // This client uses in-memory storage separate from the active ERP session.
                inviteClient.current = null;
                await client.auth.signOut({ scope: 'local' }).catch(() => undefined);
            }
        } catch {
            setError('No se pudo completar la solicitud. Reintenta en unos minutos.');
        } finally {
            busy.current = false;
            setPending(false);
        }
    };

    const sendCode = async () => {
        if (activation || busy.current) return;
        busy.current = true;
        setPending(true);
        setError('');
        setNotice('');
        try {
            const { error: requestError } = await supabase.auth.reauthenticate();
            if (requestError) {
                setError('No se pudo enviar el código. Reintenta en unos minutos.');
                return;
            }
            setNotice('Código solicitado. Revisa el contacto asociado a tu cuenta.');
        } catch {
            setError('No se pudo enviar el código. Reintenta en unos minutos.');
        } finally {
            busy.current = false;
            setPending(false);
        }
    };

    const field = 'mt-2 w-full rounded-xl border border-slate-300 bg-white px-3 py-2 text-slate-900';
    return (
        <main className="erp-account mx-auto w-full max-w-md p-3 sm:p-6">
            <section className="mt-6 rounded-2xl border border-slate-200 bg-surface-card p-4 text-slate-900 shadow-sm sm:p-6">
                <h1 className="text-xl font-bold">{activation ? 'Activa tu cuenta' : 'Cambia tu contraseña'}</h1>
                {activation && !usableLink && (
                    <p className="mt-3 text-sm" role="alert">Abre la invitación que recibiste o solicita un enlace nuevo a Informática.</p>
                )}
                {done && (
                    <>
                        <p className="mt-3 text-sm" role="status">Tu contraseña se guardó correctamente.</p>
                        <Link className="mt-3 inline-block text-sm font-semibold text-primary" to={activation ? '/login' : '/dashboard'}>
                            {activation ? 'Ir a iniciar sesión' : 'Volver al inicio'}
                        </Link>
                    </>
                )}
                {!done && (!activation || usableLink) && (
                    <form className="mt-4 space-y-4" onSubmit={submit}>
                        <p className="text-sm text-slate-600">Usa al menos 12 caracteres.</p>
                        <label className="block text-sm font-medium">
                            Nueva contraseña
                            <input className={field} type="password" autoComplete="new-password" minLength={12}
                                value={password} onChange={e => setPassword(e.target.value)} disabled={pending} required />
                        </label>
                        <label className="block text-sm font-medium">
                            Confirma la contraseña
                            <input className={field} type="password" autoComplete="new-password" minLength={12}
                                value={confirmation} onChange={e => setConfirmation(e.target.value)} disabled={pending} required />
                        </label>
                        {needsNonce && (
                            <>
                                <button className="text-sm font-semibold text-primary" type="button" onClick={() => void sendCode()} disabled={pending}>
                                    Enviar código de confirmación
                                </button>
                                <label className="block text-sm font-medium">
                                    Código de confirmación
                                    <input className={field} autoComplete="one-time-code" inputMode="numeric" value={nonce}
                                        onChange={e => setNonce(e.target.value)} disabled={pending} required />
                                </label>
                            </>
                        )}
                        {error && <p className="text-sm text-red-700" role="alert">{error}</p>}
                        {notice && <p className="text-sm text-slate-600" role="status">{notice}</p>}
                        <button type="submit" disabled={pending} className="rounded-xl bg-primary px-4 py-2 text-sm font-semibold text-on-primary disabled:opacity-60">
                            {pending ? 'Guardando…' : 'Guardar contraseña'}
                        </button>
                    </form>
                )}
            </section>
        </main>
    );
}
