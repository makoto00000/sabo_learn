# api

`backend/` のAPIを、TypeScriptで書き直してCloudflareのWorkerで動かすもの。フロントエンドはこのAPIを呼ぶ。`backend/` は、この後の変更で消す。

| API | 内容 |
|---|---|
| `POST /auth/google/callback` | Googleでログインし、トークンを返す。初めての人は登録する |
| `GET /api/v1/user` | 自分の情報を返す |
| `PUT /api/v1/user/isNewUser` | 初回のガイドを見終えたことにする |
| `PUT /api/v1/user/coin` | コインを足す |
| `PUT /api/v1/user/playlist` | プレイリストを登録する |
| `PUT /api/v1/user/wallpaper/solo`、`/multi` | 1人用、複数人用の部屋の壁紙を設定する |
| `POST /api/v1/user/music/:id`、`/wallpaper/:id` | 音楽、壁紙を買う |
| `GET /api/v1/musics`、`/wallpapers` | 売っている音楽、壁紙の一覧を返す |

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

Cloudflareのアカウントは要らない。

1. `api/.dev.vars` に `GOOGLE_CLIENT_ID=（GoogleのクライアントID）` を書く
2. リポジトリの直下で `docker compose up api front` を実行し、`https://localhost:4000` を開く

Googleでログインするには、`frontend/app/.env.local` に次の5行も要る。クライアントIDは、1と同じもの。

```sh
GOOGLE_CLIENT_ID=
GOOGLE_CLIENT_SECRET=
NEXTAUTH_URL=https://localhost:4000
NEXT_PUBLIC_ROOT_URL=https://localhost:4000
NEXTAUTH_SECRET=（好きな文字列）
```

APIだけを動かすときは、Node.js 22以上を使い、`api` で `npm ci` と `npm run dev` を実行する。データは `api/.wrangler/` に残る。

ブラウザのテスト（`frontend/app/e2e/`）は、`npm run dev:e2e` で動かしたAPIを使う。テスト用のユーザーを作る入口（`test/e2e-server.ts`）が加わるだけで、公開するAPIには入らない。

テストは `npm test`、型の確認は `npm run typecheck`。

## Cloudflareに公開する

GitHub ActionsがTerraformで公開する。手順とCPU時間の測り方は [infra/README.md](../infra/README.md) にある。
