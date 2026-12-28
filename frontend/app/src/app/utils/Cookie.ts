import { cookies } from 'next/headers'

export const getCookie = async (name: string) => {
  const cookieStore = await cookies();
  const cookie = cookieStore.get(name);
  return cookie?.value;
}

export const setCookie = async (name: string, value: string) => {
  (await cookies()).set({
    name: name,
    value: value,
    expires: Date.now() + 24 * 60 * 60 * 1000,
    httpOnly: true,
    secure: true,
    path: '/',
  })
}

export const deleteCookie = async (name: string) => {
  (await cookies()).delete(name)
}