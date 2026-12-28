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

## エラーを知らせる

思わぬエラーが起きると、`src/report.ts` が [error-receiver](../error-receiver/README.md) に知らせる。ログインに関わるものを除いて、1時間に1回issueになる。送るのは、エラーの種類、ファイル、行、関数、APIの経路だけ。エラーの文章には利用者のデータが混ざることがあるので、送らない。

公開するAPIは1つのファイルにまとまっているので、エラーからはそのファイルの行しか分からない。`build.mjs` が、ビルドのときに `src/` の行との対応表を埋め込む。

## 手元で動かす

画面と一緒に動かすときは、リポジトリの直下で `make setup` を実行する（[README.md](../README.md)）。Cloudflareのアカウントは要らない。

APIだけを動かすときは、Node.js 22以上を使い、`api` で `npm ci` と `npm run dev` を実行する。ログインも試すなら、`api/.dev.vars` に `GOOGLE_CLIENT_ID=（GoogleのクライアントID）` を書く。データは `api/.wrangler/` に残る。

ブラウザのテスト（`frontend/app/e2e/`）は、`npm run dev:e2e` で動かしたAPIを使う。テスト用のユーザーを作る入口（`test/e2e-server.ts`）が加わるだけで、公開するAPIには入らない。

テストは `npm test`、型の確認は `npm run typecheck`。

公開するのと同じ形で確かめるときは、`error-receiver` で `npm ci` と `npm run build` を実行してから、`api` で `npm run build` と `npm run test:built` を実行する。

## Cloudflareに公開する

GitHub ActionsがTerraformで公開する。手順とCPU時間の測り方は [infra/README.md](../infra/README.md) にある。
