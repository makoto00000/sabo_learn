"use client";
import styles from "@/app/signup/signup.module.scss";
import contentStyles from "@/app/components/signup/SignupContent.module.scss";
import Image from "next/image";
import Link from "next/link";
import { Suspense } from "react";
import { signIn } from "next-auth/react";
import Footer from "../components/layouts/footer/Footer";
import Loading from "../components/elements/loading/Loading";

export default function Login() {
  return (
    <Suspense fallback={<Loading />}>
      <main className="main">
        <div className={`${styles.container} background`}>
          <header className={styles.header}>
            <Link href="/">
              <Image
                className={styles.logo}
                src="/logo.png"
                width={148}
                height={35}
                alt="logo"
              ></Image>
            </Link>
          </header>
          <div className={`${styles.content} content`}>
            <div className={contentStyles.container}>
              <h1 className={contentStyles.head}>SaboLearnにログイン</h1>
              <div className={contentStyles.formContent}>
                <button
                  className={contentStyles.googleButton}
                  onClick={() =>
                    signIn(
                      "google",
                      { callbackUrl: `${process.env.NEXT_PUBLIC_ROOT_URL}` },
                      { prompt: "login" }
                    )
                  }
                >
                  <Image
                    className={contentStyles.googleLogo}
                    src="/google.png"
                    width={20}
                    height={20}
                    alt="google_logo"
                  ></Image>
                  Googleで続行
                </button>
              </div>
            </div>
          </div>
          <Footer />
        </div>
      </main>
    </Suspense>
  );
}
