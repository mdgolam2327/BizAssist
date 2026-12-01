import type { SupabaseClient } from '@supabase/supabase-js';

export const PRODUCT_IMAGE_BUCKET = 'bizassist-product-images';
const SIGNED_URL_TTL_SECONDS = 10 * 60;

export async function getProductImageUrl(supabase: SupabaseClient, path: string | null | undefined) {
  if (!path) return null;
  const { data, error } = await supabase.storage.from(PRODUCT_IMAGE_BUCKET).createSignedUrl(path, SIGNED_URL_TTL_SECONDS);
  return error ? null : data.signedUrl;
}

export async function addProductImageUrls<T extends { image_path: string | null }>(supabase: SupabaseClient, rows: T[]) {
  const paths = [...new Set(rows.map(row => row.image_path).filter((path): path is string => Boolean(path)))];
  if (!paths.length) return rows.map(row => ({ ...row, imageUrl: null as string | null }));
  const { data, error } = await supabase.storage.from(PRODUCT_IMAGE_BUCKET).createSignedUrls(paths, SIGNED_URL_TTL_SECONDS);
  const urls = new Map((error ? [] : data ?? []).map(item => [item.path, item.signedUrl]));
  return rows.map(row => ({ ...row, imageUrl: row.image_path ? urls.get(row.image_path) ?? null : null }));
}
