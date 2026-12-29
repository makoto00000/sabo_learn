import { Link } from "@tanstack/react-router";
import Image from "@/app/components/elements/Image";
import styles from "@/app/components/layouts/header/Header.module.scss"

export default function Header() {
  return(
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
  )
}