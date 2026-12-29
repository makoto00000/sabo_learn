import { Link } from "@tanstack/react-router";
import styles from "@/app/components/layouts/footer/Footer.module.scss";

export default function Footer() {
  return (
    <footer className={styles.footer}>
      <nav>
        <ul>
          <li>
            <Link to="/terms">利用規約</Link>
          </li>
          <li>
            <Link to="/privacy">プライバシーポリシー</Link>
          </li>
        </ul>
      </nav>
      <div className={styles.copyright}>
        Copyright © SaboLearn. All Rights Reserved.
      </div>
    </footer>
  );
}
