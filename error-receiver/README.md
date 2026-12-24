# error-receiver

アプリで起きたエラーを受け取り、同じエラーを1行にまとめて保存する、CloudflareのWorker。

送られてくるのは、エラーの種類、場所、APIの経路など、形の決まった欄だけ。例外の文章、URLの値、利用者のデータが混ざらないように、送る側（`backend/app/services/error_event.rb`）と受け取る側（`src/event.ts`）の両方で確かめる。

アプリ、エラーの種類、ファイル、メソッドが同じなら、同じエラーとみなす。

## 手元で動かす

Cloudflareのアカウントは要らない。Node.js 22以上を使う。

1. `error-receiver/.dev.vars` に `INGEST_KEY=好きな文字列` と書く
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
