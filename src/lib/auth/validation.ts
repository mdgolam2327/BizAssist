import { z } from 'zod';

export function normalizeIndianMobile(value: string) {
  const digits = value.replace(/[\s()-]/g, '');
  if (/^[6-9]\d{9}$/.test(digits)) return `+91${digits}`;
  if (/^\+91[6-9]\d{9}$/.test(digits)) return digits;
  return null;
}

export const emailSchema = z.string().trim().email().max(254);
export const passwordSchema = z.string().min(8).max(128).regex(/[A-Za-z]/, 'Include at least one letter.').regex(/\d/, 'Include at least one number.');

export function maskDestination(value: string, kind: 'email' | 'phone') {
  if (kind === 'phone') return `+91 ••••••${value.replace(/\D/g, '').slice(-4)}`;
  const [name, domain] = value.split('@');
  return `${name.slice(0, 1)}${'•'.repeat(Math.max(3, Math.min(name.length - 1, 8)))}@${domain}`;
}
