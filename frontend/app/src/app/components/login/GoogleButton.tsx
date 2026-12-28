import styles from "@/app/components/signup/SignupContent.module.scss";
import Image from "next/image";
import { signIn } from "next-auth/react";

export default function GoogleButton() {
  return (
    <button
      className={styles.googleButton}
      onClick={() =>
        signIn(
          "google",
          { callbackUrl: `${process.env.NEXT_PUBLIC_ROOT_URL}` },
          { prompt: "login" }
        )
      }
    >
      <Image
        className={styles.googleLogo}
        src="/google.png"
        width={20}
        height={20}
        alt="google_logo"
      ></Image>
      Googleで続行
    </button>
  );
}
