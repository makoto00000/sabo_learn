# error-receiver

アプリで起きたエラーを受け取り、同じエラーを1行にまとめて保存する、CloudflareのWorker。

送られてくるのは、エラーの種類、場所、APIの経路など、形の決まった欄だけ。例外の文章、URLの値、利用者のデータが混ざらないように、送る側（`backend/app/services/error_event.rb`）と受け取る側（`src/event.ts`）の両方で確かめる。

アプリ、エラーの種類、ファイル、メソッドが同じなら、同じエラーとみなす。

保存したエラーは、GitHub Actions（`.github/workflows/error_issues.yml`）が1時間に1回読み、新しいものを `error-found` ラベルのissueにする。ログインや権限に関わるおそれがあるエラーは、issueにせず件数だけを実行結果に出す。

## 手元で動かす

Cloudflareのアカウントは要らない。Node.js 22以上を使う。

1. `error-receiver/.dev.vars` に `INGEST_KEY=好きな文字列` と `READ_KEY=別の文字列` の2行を書く。`INGEST_KEY` は送る鍵、`READ_KEY` は読む鍵
2. `error-receiver` で `npm ci` と `npm run dev` を実行する
3. `backend/.env` に次の2行を書き、backendを起動し直す

```sh
ERROR_RECEIVER_URL=http://host.docker.internal:8787/errors
ERROR_RECEIVER_KEY=INGEST_KEYと同じ文字列
```

保存された内容は、次のコマンドで見られる。

```sh
npx wrangler d1 execute error-receiver --local --command "SELECT * FROM errors"
```

`ERROR_RECEIVER_URL` がなければ、backendは何も送らない。

Actionsと同じ方法で読むときは、`READ_KEY` を使う。

```sh
curl -H "Authorization: Bearer READ_KEYの値" http://localhost:8787/errors
```

## Cloudflareに公開する

`error-receiver` で、上から順に実行する。鍵とCloudflareの認証情報は、コミットもAIへの受け渡しもしない。

1. Cloudflareのアカウントを作り、`npx wrangler login` でログインする
2. `npx wrangler d1 create error-receiver` でデータベースを作る。設定ファイルに書き足すかを聞かれたら断り、表示された `database_id` を `wrangler.jsonc` の `database_id` に書く
3. `npx wrangler d1 migrations apply error-receiver --remote` で表を作る
4. 次のコマンドで、2つの鍵をファイルに作る。このファイルはgitの対象外になっている

```sh
(umask 077; printf 'INGEST_KEY=%s\nREAD_KEY=%s\n' "$(openssl rand -hex 32)" "$(openssl rand -hex 32)" > .env.deploy)
```

5. `npx wrangler deploy --secrets-file .env.deploy` で公開する。表示されたURLの末尾に `/errors` を付けたものが、送り先と読み取り先になる
6. GitHubのリポジトリのSettings → Secrets and variables → Actionsで、次の2つをRepository secretsに登録する

| 名前 | 値 |
|---|---|
| `ERROR_RECEIVER_URL` | `https://` で始まり `/errors` で終わるURL |
| `ERROR_RECEIVER_READ_KEY` | `.env.deploy` の `READ_KEY` の値 |

7. `backend/.env` の `ERROR_RECEIVER_URL` を同じURLに、`ERROR_RECEIVER_KEY` を `INGEST_KEY` の値にする。登録が済んだら `.env.deploy` を消す
8. Actionsの「Error to Issue」を手で動かすと、作る予定のissueが実行結果に出る。`post` にチェックを入れると、実際に作る

2つの登録がそろうまで、「Error to Issue」は何もせずに終わる。
