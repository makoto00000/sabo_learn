import styles from "@/app/unsupported/unsupported.module.scss";

export default function ErrorPage() {
  return (
    <div className={`${styles.container} background`}>
      <div className={`${styles.content} content`}>
        <h1 className={styles.title}>エラーが起きました。</h1>
        <button type="button" className={styles.link} onClick={() => window.location.reload()}>もう一度読み込む</button>
        {/* Not a Link: this loads the page anew, so it also works when "/" itself failed. */}
        <a className={styles.link} href="/">トップへ戻る</a>
      </div>
    </div>
  );
}
