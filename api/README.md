# api

画面が呼ぶAPI。TypeScriptで書き、CloudflareのWorkerで動かす。以前はRailsで動いていた。

| API | 内容 |
|---|---|
| `POST /api/v1/session` | Googleのログイン画面から戻ってきた人をログインさせ、Cookieにトークンを入れる。初めての人は登録する |
| `DELETE /api/v1/session` | ログアウトする |
| `POST /auth/google/callback` | Next.js版の画面のためのログイン。トークンを返す。公開したWorkerには届かない |
| `GET /api/v1/user` | 自分の情報を返す |
| `PUT /api/v1/user/isNewUser` | 初回のガイドを見終えたことにする |
| `PUT /api/v1/user/coin` | コインを足す |
| `PUT /api/v1/user/playlist` | プレイリストを登録する |
| `PUT /api/v1/user/wallpaper/solo`、`/multi` | 1人用、複数人用の部屋の壁紙を設定する |
| `POST /api/v1/user/music/:id`、`/wallpaper/:id` | 音楽、壁紙を買う |
| `GET /api/v1/musics`、`/wallpapers` | 売っている音楽、壁紙の一覧を返す |

ログインはGoogleだけ。

トークンは24時間で使えなくなる。データベースにはトークンのハッシュだけを保存する。

## Railsのときと同じ動きか確かめる

`contract/requests.json` に、最初のデータと送るリクエストを書いてある。`contract/expected.json` は、それをRailsに送ったときの応答と、データベースの変化の記録。`api/test/contract.test.ts` が、同じリクエストをこのAPIに送り、記録と同じになるかを確かめる。

動きをわざと変えるときは、`expected.json` の該当する部分も同じPRで直す。

## エラーを知らせる

思わぬエラーが起きると、`src/report.ts` が [error-receiver](../error-receiver/README.md) に知らせる。ログインに関わるものを除いて、1時間に1回issueになる。送るのは、エラーの種類、ファイル、行、関数、APIの経路だけ。エラーの文章には利用者のデータが混ざることがあるので、送らない。

公開するAPIは1つのファイルにまとまっているので、エラーからはそのファイルの行しか分からない。`build.mjs` が、ビルドのときに `src/` の行との対応表を埋め込む。

## 手元で動かす

画面と一緒に動かすときは、リポジトリの直下で `make setup` を実行する（[README.md](../README.md)）。Cloudflareのアカウントは要らない。

APIだけを動かすときは、Node.js 22以上を使い、`api` で `npm ci` と `npm run dev` を実行する。ログインも試すなら、`api/.dev.vars` に `GOOGLE_CLIENT_ID=（GoogleのクライアントID）` を書く。データは `api/.wrangler/` に残る。

ブラウザのテスト（`frontend/app/e2e/`）は、`npm run dev:app` で動かしたWorkerを使う。公開するものと同じく、APIと、`frontend/app` で `npx vite build` して作った画面が1つに入る。Next.js版を試すときは、APIだけの `npm run dev:e2e` を使う。どちらも、テスト用のユーザーを作る入口（`test/e2e-server.ts`）が加わるだけで、それは公開するAPIには入らない。

テストは `npm test`、型の確認は `npm run typecheck`。

公開するのと同じ形で確かめるときは、`error-receiver` で `npm ci` と `npm run build` を実行してから、`api` で `npm run build` と `npm run test:built` を実行する。

## Cloudflareに公開する

GitHub ActionsがTerraformで公開する。手順とCPU時間の測り方は [infra/README.md](../infra/README.md) にある。
