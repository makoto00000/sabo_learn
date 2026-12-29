# オンライン自習室アプリ Sabo Learn（サボラーン）

## 概要

- 学生、社会人などテストや資格取得に向けて勉強しなければならない人。
- 自宅で１人で勉強をしていても、ついサボってしまう。
- カフェやコワーキングスペースなどは、お金がかかるので毎日通うのは難しい。

このような方々に、「サボらない自習環境」を提供するアプリ。

リンク: [Sabo Learn（サボラーン）](https://app.sabolearn.com)
![sabolearn_eyecatch](https://github.com/makoto00000/sabo_learn/assets/65654634/be9f8710-4915-4636-9d13-c1295802646a)

### 解説記事（Zenn）

開発の背景についても紹介しています。

URL: <https://zenn.dev/makoto00000/articles/c951f56eeff777>

## 手元で動かす

Dockerが要る。

```sh
make setup
```

1. 1回目は `.env` ができて止まる。足りない値の名前が出るので、`.env` に書く
2. もう一度 `make setup` を動かす。画面、API、通話の接続サーバーが起動し、音楽と壁紙のデータが入る
3. `使えます` と出たら、Google Chromeで http://localhost:4000 を開き、Googleでログインする

`.env` に書く値は、[Google Cloudの画面](https://console.cloud.google.com/auth/clients)で「ウェブ アプリケーション」のクライアントを作ると表示される。クライアントには、次のアドレスを登録する。

| 欄 | アドレス |
|---|---|
| 承認済みのJavaScript生成元 | `http://localhost` と `http://localhost:4000` |
| 承認済みのリダイレクトURI | `http://localhost:4000/api/v1/session` |

| コマンド | すること |
|---|---|
| `make up` | 起動する |
| `make down` | 止める。データは残る |
| `make reset` | 止めて、手元のデータを消す |

## 使用技術

- API: TypeScript（Hono）、Cloudflare Workers、D1
- Frontend: React、Vite、TanStack Router ( eslint )
- Socket Server: Node.js, socket.io
- Infra: Cloudflare ( Terraform ), Docker & docker-compose

### API (Cloudflare Workers)

主要ライブラリ

- `hono`: APIのルーティング。
- `jose`: GoogleのIDトークンの検証。

詳しくは [api/README.md](api/README.md)。

### Frontend (React)

Next.jsからViteへ移している途中。画面の部品は `frontend/app/src/app/` の1つだけで、Next.jsの機能を使うところは、Viteでは `frontend/app/src/vite/` のファイルに替わる。手元の起動はViteを使い、CIは両方を確かめる。

主要ライブラリ

- `ress`: リセットCSSを簡便に記述できる。
- `sass`: cssをscssで記述するため。
- `dnd-kit`: ドラッグ&ドロップでの並び替え機能を実装するため。
- `react-countup`: カウントアップアニメーションを簡単に実装できる。
- `socket.io-client`: socket.ioを利用するため。

### Socket Server (Node.js / Socket.io)

主要ライブラリ

- `nodemon`: コードの変更時に自動でサーバーを再起動してくれる。
- `socket.io`: サーバーとクライアントの間のリアルタイム通信を行うため。WebRTCでsdp/candidateを交換する目的で導入。

### インフラ

- 開発環境（画面、API、Socket Server）は、すべてDockerコンテナで動かす
- APIと、エラーを受け取る [error-receiver](error-receiver/README.md) は、TerraformでCloudflareに作る。手順は [infra/README.md](infra/README.md)
- 画面とSocket Serverは、まだ公開していない

## ER 図

![ER図](https://github.com/makoto00000/sabo_learn/assets/65654634/630dfd45-275d-4bb7-b97a-274508efaefe)

## 以前の構成（AWS）

2024年に公開したときの構成。APIはRailsで動いていた。今は止めて、片付けてある。

![インフラ構成図](https://github.com/makoto00000/sabo_learn/assets/65654634/de75ef3c-dbcb-40e3-8c32-14eed87d46a6)

利用サービス

- `ECS (Fargate)`: コンテナ向けサーバーレスコンピューティングエンジン。この中に Rails / Nginx の Dockerイメージを入れて稼働。
- `ECR`: Rails/Nginxと、SocketServerのDockerイメージを保存。
- `RDS (MySQL)`: AWS が用意しているスケーラブルなデータベースエンジン。冗長化によってシステムの可用性を高めるためMultiAZ構成を採用。
- `ALB`: 負荷分散を担うロードバランシングサービス。２つのRails/Nginxタスクへ負荷分散を行っている。
- `Route53`: サイトの独自ドメイン化に使用。アプリケーション、API、Socketサーバー用にそれぞれサブドメインを作成。
- `ACM`: サイトの https 化に使用。
- `Amplify`: FrontのNext.jsをデプロイするために使用。簡易的にデプロイが可能で、githubと連携した自動デプロイも導入。
- `CloudWatch`: エラーを監視し、`SNS`,`ChatBot`経由でSlackへ通知。

## 機能一覧

### ユーザー利用機能

#### ログイン機能

- googleアカウントを利用したユーザー登録（OAuth認証）

#### 自習室機能

- 滞在時間に応じてコインが付与される
- オーディオプレイヤーで音楽を再生できる
- 動体検知カメラによりユーザーのサボりを判定（サボり判定中は時間が止まる）
- （マルチ部屋の場合）最大4人までのビデオ映像が画面に表示される

#### ショップ機能

- 獲得したコインを消費して、背景画像、音楽を購入することができる

#### 設定機能

- ソロ部屋、マルチ部屋それぞれに、購入した背景画像を設定することができる
- 購入した音楽からプレイリストを作成し、オーディオプレイヤーで再生できる

#### UI

- プレイリストはドラッグ&ドロップで作成。曲順も設定可能
- スマホ（縦横両方）、タブレットへのレスポンシブ対応
- 初めてのユーザーに対してログイン後にコーチマークを表示

#### セキュリティ

- フロント側のログイン機能はNext Authで実装
- ログインのトークンを、cookieとしてHttp Only属性と、Secure属性を付与して保存
- APIへのリクエストを行うfetch関数は、すべてサーバー側で行うため、リクエスト情報は公開されない
- Socket ServerにはCORS設定を行い、アクセスできるオリジンを制限
- ビデオカメラにはモザイク処理をかけてプライバシーに配慮。WebRTCに乗せるビデオは、モザイク化したビデオを一度canvas化し、再度ビデオに変換することで、モザイク除去できない仕組み

### ユーザー非利用機能

- 開発環境はDockerによりコンテナ化
- Socket Serverを使用してリアルタイムにsdp / candidateを交換
- github actionsで自動テスト実行（API、画面、E2E、ESLint）
- APIは、マージしたあとに人が承認すると、github actionsがCloudflareにデプロイ
- APIで起きたエラーは、自動でissueに登録

## アップデート予定（追加したい機能）

- 追加機能
  - ホワイトノイズ、環境音、雑音などのBGMを追加
  - SHOPにソート機能、タグ検索を追加
  - ビデオのフレームを購入
  - 休憩室機能
  - ポモドーロタイマー
  - フレンド機能
  - ランキング機能
  - 学習時間を記録しグラフ化
  - 他人の学習時間を見える化
  - ビデオではなくバーチャルキャラ化 + アバター購入
  - 目標設定機能（他人の目標も見られる）

- マッチングにロジック追加
  - ユーザータイプを診断し、それに応じてマッチング

- ボーナスコイン
  - 朝型夜型診断とボーナスコイン
  - スマホ連携によりコイン獲得量アップ
  - 勉強時間に応じてボーナスコイン獲得
  - マルチルームは人数によってボーナスコイン

## リリースノート

### ver 1.1.0

2024年4月28日

新規登録者へのチュートリアルを表示

### ver 1.0.0  

2024年4月25日

Sabo Learn リリース
