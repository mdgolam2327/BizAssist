import { NextResponse, type NextRequest } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { grantRecoverySession } from '@/lib/auth/recovery-session';

export async function GET(request:NextRequest){
  const code=request.nextUrl.searchParams.get('code');
  if(!code)return NextResponse.redirect(new URL('/login?error=verification',request.url));
  try{
    const supabase=await createClient();
    const {error}=await supabase.auth.exchangeCodeForSession(code);
    if(error)return NextResponse.redirect(new URL('/login?error=verification',request.url));
    const {data:{user}}=await supabase.auth.getUser();
    if(!user)return NextResponse.redirect(new URL('/login?error=verification',request.url));
    await grantRecoverySession(user.id);
    return NextResponse.redirect(new URL('/reset-password',request.url));
  }catch(error){
    console.error('Password recovery callback failed',error);
    return NextResponse.redirect(new URL('/login?error=recovery-config',request.url));
  }
}
