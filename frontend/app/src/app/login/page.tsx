import styles from "./login.module.scss";
import contentStyles from "@/app/components/login/LoginContent.module.scss";
import Image from "@/app/components/elements/Image";
import { Link } from "@tanstack/react-router";
import GoogleButton from "@/app/components/login/GoogleButton";
import Footer from "../components/layouts/footer/Footer";

export default function Login() {
  return (
    <main className="main">
      <div className={`${styles.container} background`}>
        <header className={styles.header}>
          <Link to="/">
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
              <GoogleButton />
            </div>
          </div>
        </div>
        <Footer />
      </div>
    </main>
  );
}
