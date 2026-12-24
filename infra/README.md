# infra

Cloudflareに置くものを、コードで管理する。

| 管理するもの | どこに書くか | 何が反映するか |
|---|---|---|
| データベース（D1）そのもの | `infra/main.tf` | Terraform |
| データベースの中の表 | `error-receiver/migrations/` | Wrangler |
| Workerのコードと設定 | `error-receiver/src/`、`error-receiver/wrangler.jsonc` | Wrangler |
| Workerに渡す2つの鍵 | GitHubのsecrets | Wrangler |

鍵をTerraformに渡さないのは、Terraformが管理のために持つファイル（state）に値が残るのを避けるため。stateはCloudflareのR2に置く。

## 変えるとき

1. 上のファイルをPRで変える。`infra/` の変更は、CIが書き方を検査する
2. `develop` にマージすると、Actionsの「Cloudflare Deploy」が動き、変更の予定を実行結果に出して止まる
3. 予定を見て承認すると、反映して、公開したWorkerから一覧を読めることまで確かめる

データベースの作り直しになる変更は、中のデータが消えるので、Terraformが失敗させる。ただし、`main.tf` から定義ごと消した場合は止まらず、予定に `delete` と出る。承認の前に必ず見る。

## 最初の準備

1回だけ行う。トークンと鍵は、コミットもAIへの受け渡しもしない。

### Cloudflare

1. アカウントを作る
2. R2を使えるようにし、`sabo-learn-tfstate` という名前のバケットを作る。[無料枠で使う場合も、購入の手続きが要る](https://developers.cloudflare.com/r2/get-started/)
3. 「Workers & Pages」を開き、「Your subdomain」に `workers.dev` のサブドメインが出ていることを確かめる
4. 「Account API tokens」で、次の2つのトークンを作る

| 用途 | 権限 |
|---|---|
| 予定を出す（読み取りだけ） | D1 Read、Workers R2 Storage Read |
| 反映する | D1 Edit、Workers R2 Storage Edit、Workers Scripts Edit |

### GitHub

1. Settings → Environmentsで、2つのenvironmentを作る。どちらも、使えるブランチを `develop` だけにする。`cloudflare` には、承認する人（Required reviewers）として自分を入れる
2. 次の値を登録する。2つの鍵は `openssl rand -hex 32` で別々に作る

| 登録する場所 | 名前 | 値 |
|---|---|---|
| environment `cloudflare-plan` | `CLOUDFLARE_READ_TOKEN` | 読み取りだけのトークン |
| environment `cloudflare` | `CLOUDFLARE_API_TOKEN` | 反映するトークン |
| environment `cloudflare` | `ERROR_RECEIVER_INGEST_KEY` | エラーを送る鍵 |
| Repository secrets | `CLOUDFLARE_ACCOUNT_ID` | CloudflareのアカウントID |
| Repository secrets | `ERROR_RECEIVER_READ_KEY` | エラーを読む鍵 |

3. Repository variablesに `CLOUDFLARE_DEPLOY` を `true` で登録する。environmentを作る前に登録すると、承認なしで動くおそれがあるので、最後に行う
4. Actionsの「Cloudflare Deploy」を手で動かし、予定を見て承認する
5. 公開できたら、Repository secretsに `ERROR_RECEIVER_URL` を `https://error-receiver.（サブドメイン）.workers.dev/errors` で登録する。ここから、保存したエラーが1時間に1回issueになる
