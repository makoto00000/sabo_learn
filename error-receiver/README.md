# error-receiver

アプリで起きたエラーを受け取り、同じエラーを1行にまとめて保存する、CloudflareのWorker。

送られてくるのは、エラーの種類、場所、APIの経路など、形の決まった欄だけ。例外の文章、URLの値、利用者のデータが混ざらないように、送る側（`api/src/report.ts`）と受け取る側（`src/event.ts`）の両方で確かめる。

送れるのは、同じCloudflareのアカウントのWorkerだけ（service binding）。インターネットからは送れず、鍵を使って読めるだけ。

アプリ、エラーの種類、ファイル、メソッドが同じなら、同じエラーとみなす。

画面で起きたエラーは、APIの `POST /api/v1/user/errors` を通して受け取り、別の表に保存する。送るのは `frontend/app/src/reports.ts` で、公開する画面のビルドにだけ入る。

場所は、ビルドしたファイルの行と列の数字で届く。元のコードの行に戻すためのsource mapは、公開するときにGitHub Actionsのartifact（`screen-maps-<コミット>`）として90日間残す。GitHub Actionsはissueを作る前にこれを読み、エラーの種類、ファイル、その行のコードが同じなら、同じエラーとみなす。自分たちのコードを通っていないものは、issueにせず、起きた画面と回数を実行結果に出す。

送り手はブラウザなので、ログインした人なら誰でも偽のエラーを送れる。保存した内容はいずれAIが読むので、文章を書ける欄を作らない。どの欄も、決めた一覧のどれか、数字、ビルドしたファイルの名前のどれかにする（`src/screen_error.ts`）。D1の1日の上限を使い切られないように、保存するのは200行まで、1行の回数は100までにし、7日起きなかったものは消す。

保存したエラーは、GitHub Actions（`.github/workflows/error_issues.yml`）が1時間に1回読み、新しいものを `error-found` ラベルのissueにする。ログインや権限に関わるおそれがあるエラーは、issueにせず件数だけを実行結果に出す。

変数 `AI_AUTO_START` が `true` なら、続けてAIがそのissueを1件直し始める。1つのissueで自動で始めるのは1回、全体では直近24時間に3回までにする。始めたissueには `ai-started` ラベルが付く。止めるには、GitHubの画面（Settings > Secrets and variables > Actions > Variables）で変数を消す。

自動で始まらなかったissueや、やり直したいissueは、人が `ai-implement` ラベルを付けると、AIが直してPRを作る。足したテストが、直す前のコードで同じエラー（種類、ファイル、メソッドが同じ。画面では、メソッドの代わりにその行のコード）を起こすかを、スクリプトが確かめる。Reactの中で止まったエラーは、テストの記録に自分たちの行が出ず、同じエラーかを確かめられないので、ラベルを付けても、人が直すように答えて止まる。

## 手元で動かす

Cloudflareのアカウントは要らない。Node.js 22以上を使い、`npm ci` のあとに次を動かす。

- `npm test`: このWorkerだけのテスト
- `api` の `npm run test:built`: APIでエラーを起こし、ここに保存されるまでのテスト。先に、両方で `npm run build` を動かす

## Cloudflareに公開する

GitHub ActionsがTerraformで公開する。準備と手順は [infra/README.md](../infra/README.md) にある。
