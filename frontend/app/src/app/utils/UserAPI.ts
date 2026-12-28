import { getCookie } from "@/app/utils/Cookie";
import { User } from "@/app/types/User";

export const getCurrentUser: () => Promise<User | null> = async () => {
  const token = await getCookie("token");

  try {
    const res = await fetch(`${process.env.API_URL}/api/v1/user`, {
      cache: "no-store",
      headers: { Authorization: `Bearer ${token}` },
    });
    if (res.ok) {
      const currentUser: {user: User} = await res.json();
      return currentUser.user;
    } else {
      return null;
    }
    
  } catch (error) {
    console.log(error)
    return null;
  }
};