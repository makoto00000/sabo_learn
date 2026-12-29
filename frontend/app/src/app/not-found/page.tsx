import styles from "@/app/unsupported/unsupported.module.scss";
import { Link } from "@tanstack/react-router";

export default function NotFound() {
  return (
    <div className={`${styles.container} background`}>
      <div className={`${styles.content} content`}>
        <h1 className={styles.title}>404</h1>
        <p className={styles.text}>ページが見つかりません。</p>
        <Link className={styles.link} to="/">戻る</Link>
      </div>
    </div>
  );
}
