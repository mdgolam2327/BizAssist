import 'server-only';
import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { cookies } from 'next/headers';

const COOKIE_NAME = 'bizassist_recovery_session';
const MAX_AGE_SECONDS = 10 * 60;
type RecoveryClaims = { sub: string; exp: number; nonce: string };

function secret() {
  const value = process.env.RECOVERY_SESSION_SECRET;
  if (!value || value.length < 32) throw new Error('Recovery session signing key is not configured.');
  return value;
}
function sign(payload: string) { return createHmac('sha256', secret()).update(payload).digest('base64url'); }

export async function grantRecoverySession(userId: string) {
  const claims: RecoveryClaims = { sub: userId, exp: Math.floor(Date.now() / 1000) + MAX_AGE_SECONDS, nonce: randomBytes(24).toString('base64url') };
  const payload = Buffer.from(JSON.stringify(claims)).toString('base64url');
  const jar = await cookies();
  jar.set(COOKIE_NAME, `${payload}.${sign(payload)}`, { httpOnly: true, secure: process.env.NODE_ENV === 'production', sameSite: 'lax', path: '/', maxAge: MAX_AGE_SECONDS });
}

export async function hasRecoverySession(userId: string) {
  const raw = (await cookies()).get(COOKIE_NAME)?.value;
  if (!raw) return false;
  const [payload, signature, extra] = raw.split('.');
  if (!payload || !signature || extra) return false;
  let expected: string;
  try { expected = sign(payload); } catch { return false; }
  const a = Buffer.from(signature);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !timingSafeEqual(a, b)) return false;
  try {
    const claims = JSON.parse(Buffer.from(payload, 'base64url').toString()) as RecoveryClaims;
    return claims.sub === userId && claims.exp > Math.floor(Date.now() / 1000) && typeof claims.nonce === 'string' && claims.nonce.length > 0;
  } catch { return false; }
}

export async function clearRecoverySession() {
  (await cookies()).set(COOKIE_NAME, '', { httpOnly: true, secure: process.env.NODE_ENV === 'production', sameSite: 'lax', path: '/', maxAge: 0 });
}
