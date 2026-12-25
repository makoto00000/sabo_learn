# error-receiver

アプリで起きたエラーを受け取り、同じエラーを1行にまとめて保存する、CloudflareのWorker。

送られてくるのは、エラーの種類、場所、APIの経路など、形の決まった欄だけ。例外の文章、URLの値、利用者のデータが混ざらないように、送る側と受け取る側（`src/event.ts`）の両方で確かめる。

| 送る側 | 送り方 |
|---|---|
| `api`（`api/src/report.ts`） | Cloudflareの中で、Workerから直接渡す（service binding）。インターネットを通らないので、鍵は要らない |
| `backend`（`backend/app/services/error_event.rb`） | `POST /errors` に、鍵を付けて送る |

アプリ、エラーの種類、ファイル、メソッドが同じなら、同じエラーとみなす。

保存したエラーは、GitHub Actions（`.github/workflows/error_issues.yml`）が1時間に1回読み、新しいものを `error-found` ラベルのissueにする。ログインや権限に関わるおそれがあるエラーは、issueにせず件数だけを実行結果に出す。

## 手元で動かす

次の手順は、`backend` から送るときのもの。`api` は、手元ではエラーを送らず、ターミナルに出すだけ。2つをつないだ動きは、`api` の `npm run test:built` で確かめる。

Cloudflareのアカウントは要らない。Node.js 22以上を使う。

1. 鍵を2つ決める。`dev-ingest` は送る鍵、`dev-read` は読む鍵の例。Workerに渡すのは鍵ではなくハッシュなので、次のコマンドで `error-receiver/.dev.vars` に書く

```sh
hash() { printf %s "$1" | openssl dgst -sha256 -r | cut -d' ' -f1; }
printf 'INGEST_KEY_SHA256=%s\nREAD_KEY_SHA256=%s\n' "$(hash dev-ingest)" "$(hash dev-read)" > error-receiver/.dev.vars
```

2. `error-receiver` で `npm ci` と `npm run dev` を実行する
3. `backend/.env` に次の2行を書き、backendを起動し直す

```sh
ERROR_RECEIVER_URL=http://host.docker.internal:8787/errors
ERROR_RECEIVER_KEY=dev-ingest
```

保存された内容は、次のコマンドで見られる。

```sh
npx wrangler d1 execute error-receiver --local --command "SELECT * FROM errors"
```

`ERROR_RECEIVER_URL` がなければ、backendは何も送らない。

Actionsと同じ方法で読むときは、読む鍵を使う。

```sh
curl -H "Authorization: Bearer dev-read" http://localhost:8787/errors
```

## Cloudflareに公開する

GitHub ActionsがTerraformで公開する。準備と手順は [infra/README.md](../infra/README.md) にある。

公開したWorkerに手元のbackendからエラーを送るときは、`infra/sender.env` の2行を `backend/.env` に書く。
