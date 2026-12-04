export function readInviteHash(hash: string): string | null {
    const params = new URLSearchParams(hash.startsWith('#') ? hash.slice(1) : hash);
    const token = params.get('token_hash');
    return params.size === 1 && token && /^[a-zA-Z0-9_-]{20,256}$/.test(token) ? token : null;
}

export function validateNewPassword(password: string, confirmation: string): string | null {
    if (Array.from(password).length < 12) return 'La contraseña debe tener al menos 12 caracteres.';
    if (password !== confirmation) return 'Las contraseñas no coinciden.';
    return null;
}
