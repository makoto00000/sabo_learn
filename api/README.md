# api

`backend/` のAPIを、TypeScriptで書き直してCloudflareのWorkerで動かすもの。今あるのは次の2つで、残りは `backend/` にある。フロントエンドは、まだ `backend/` を呼んでいる。

| API | 内容 |
|---|---|
| `POST /auth/google/callback` | Googleでログインし、トークンを返す。初めての人は登録する |
| `GET /api/v1/user` | 自分の情報を返す |

ログインはGoogleだけにする。パスワードの登録とログインは移さない。

トークンは24時間で使えなくなる。データベースにはトークンのハッシュだけを保存する。

## Railsと同じ動きか確かめる

`contract/requests.json` に、最初のデータと送るリクエストを書いてある。`contract/expected.json` は、それをRailsに送ったときの応答と、データベースの変化の記録。

- `backend/spec/requests/contract_spec.rb` は、記録が今のRailsと合うかを確かめる
- `api/test/contract.test.ts` は、同じリクエストを新しいAPIに送り、記録と同じになるかを確かめる

リクエストを足したら、`backend` で次を動かして記録を作り直す。

```sh
RECORD=1 bundle exec rspec spec/requests/contract_spec.rb
```

## 手元で動かす

Cloudflareのアカウントは要らない。Node.js 22以上を使う。

1. `api/.dev.vars` に `GOOGLE_CLIENT_ID=（GoogleのクライアントID）` を書く
2. `api` で `npm ci` と `npm run dev` を実行する

テストは `npm test`、型の確認は `npm run typecheck`。

## Cloudflareに公開する

GitHub ActionsがTerraformで公開する。手順とCPU時間の測り方は [infra/README.md](../infra/README.md) にある。
