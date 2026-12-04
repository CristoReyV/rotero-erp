import { BookOpen, ExternalLink, Keyboard, Mail } from 'lucide-react';
import { Modal } from '@/components/ui/Modal';

export function HelpDialog({ onClose }: { onClose: () => void }) {
    return (
        <Modal title="Centro de Ayuda" onClose={onClose}>
        {/* Content */}
        <div className="space-y-4">
            {/* Quick links */}
            <div>
                <h3 className="text-[10px] font-bold text-slate-400 uppercase tracking-wider mb-3">Recursos</h3>
                <div className="space-y-2">
                    <a
                        href="/docs/beta_guide/GUIA_DE_USO.md"
                        target="_blank"
                        rel="noreferrer"
                        className="flex items-center gap-3 p-3 rounded-xl border border-slate-100 hover:border-primary/20 hover:bg-primary/[0.02] transition-all group"
                    >
                        <div className="p-2 bg-blue-50 text-blue-500 rounded-lg group-hover:bg-blue-100 transition-colors">
                            <BookOpen size={16} strokeWidth={2} />
                        </div>
                        <div className="min-w-0 flex-1 break-words">
                            <p className="text-sm font-bold text-slate-700">Guía de Uso</p>
                            <p className="text-[11px] text-slate-400 font-medium">Manual completo del ERP</p>
                        </div>
                        <ExternalLink size={14} className="text-slate-300" />
                    </a>
                </div>
            </div>

            {/* Keyboard shortcuts */}
            <div>
                <h3 className="text-[10px] font-bold text-slate-400 uppercase tracking-wider mb-3">Atajos de Teclado</h3>
                <div className="bg-slate-50 rounded-xl p-4 space-y-2.5">
                    <div className="flex items-center justify-between">
                        <span className="text-xs font-medium text-slate-600">Buscar</span>
                        <div className="flex gap-1">
                            <kbd className="px-1.5 py-0.5 text-[10px] font-bold text-slate-400 bg-white border border-slate-200 rounded shadow-sm">⌘</kbd>
                            <kbd className="px-1.5 py-0.5 text-[10px] font-bold text-slate-400 bg-white border border-slate-200 rounded shadow-sm">K</kbd>
                        </div>
                    </div>
                    <div className="flex items-center justify-between">
                        <span className="text-xs font-medium text-slate-600">Cerrar panel</span>
                        <kbd className="px-1.5 py-0.5 text-[10px] font-bold text-slate-400 bg-white border border-slate-200 rounded shadow-sm">Esc</kbd>
                    </div>
                </div>
            </div>

            {/* Support */}
            <div>
                <h3 className="text-[10px] font-bold text-slate-400 uppercase tracking-wider mb-3">Soporte</h3>
                <div className="flex items-center gap-3 rounded-xl border bg-surface p-3">
                    <div className="p-2 bg-emerald-50 text-emerald-500 rounded-lg">
                        <Mail size={16} strokeWidth={2} />
                    </div>
                    <div>
                        <p className="break-all text-sm font-bold text-slate-700">soporte@rotero.mx</p>
                        <p className="text-[11px] text-slate-400 font-medium">Lun-Vie 9:00 – 18:00 CST</p>
                    </div>
                </div>
            </div>
        </div>

        {/* Footer */}
        <div className="rounded-b-2xl border-t bg-surface px-3 py-4">
            <p className="text-[10px] text-slate-400 font-medium text-center">
                © 2026 WLS Rotero · Todos los derechos reservados
            </p>
        </div>
        </Modal>
    );
}
