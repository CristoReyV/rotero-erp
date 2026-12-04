import type { ComponentPropsWithoutRef } from 'react';

/** HTML control and variants adapted from SMART-SAE@b6a40de, src/components/ui/Button.tsx. */
export function Button({ variant = 'secondary', type = 'button', className = '', ...props }:
    ComponentPropsWithoutRef<'button'> & { variant?: 'primary' | 'secondary' }) {
    return <button {...props} type={type} className={`erp-button erp-button-${variant} ${className}`} />;
}
