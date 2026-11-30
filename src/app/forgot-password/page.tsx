import { AuthFrame } from '@/components/auth/AuthFrame';
import ForgotPasswordForm from './ForgotPasswordForm';
import Link from 'next/link';
export default function ForgotPassword(){return <AuthFrame active="signin"><p className="m-0 text-xs font-bold uppercase tracking-widest text-[#168767]">Account recovery</p><h1 className="font-display mb-2 mt-2 text-3xl font-extrabold">Forgot Password?</h1><ForgotPasswordForm/><p className="mb-0 mt-6 text-center text-sm"><Link href="/login" className="font-medium text-[#168767] no-underline hover:underline">Back to Sign In</Link></p></AuthFrame>}
