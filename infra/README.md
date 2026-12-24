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

## まとめて作る

先に、画面で次の2つを済ませる。

1. Cloudflareのアカウントを作る
2. [R2の画面](https://dash.cloudflare.com/?to=/:account/r2/overview)で、利用の手続きをする。[無料枠で使う場合も要る](https://developers.cloudflare.com/r2/get-started/)

あとは、ターミナルで次を動かす。

```sh
infra/setup.sh up
```

1. ブラウザが開くので、Cloudflareの操作を許可する
2. バケット、トークン、GitHubのenvironmentと鍵が作られ、最初のデプロイが始まる
3. 表示されたページで予定を見て承認する。データベース、表、Workerができ、`完了` と出れば終わり

途中で止まったら、出ている理由を直して、もう一度動かす。すでにあるものは使い、トークンと鍵は新しいものに替える。

- 動かすのは人が行う。動いている間はCloudflareにログインしているので、AIには任せない。終わるとログアウトする
- トークンと鍵は表示せず、そのままGitHubに登録する。手元のbackendから送るのに使う鍵だけは、`infra/sender.env` にも書く（コミットされない）。トークンの期限は1年で、切れる前にもう一度 `up` を動かす

| 作るもの | 名前 |
|---|---|
| R2のバケット | `sabo-learn-tfstate` |
| 予定を出すトークン（読み取りだけ） | `sabo-learn-plan`：D1 Read、Workers R2 Storage Read |
| 反映するトークン | `sabo-learn-deploy`：D1 Write、Workers R2 Storage Write、Workers Scripts Write |
| environment | `cloudflare-plan`、`cloudflare`（承認が要る）。どちらも `develop` だけで使える |
| environmentのsecrets | `CLOUDFLARE_READ_TOKEN`、`CLOUDFLARE_API_TOKEN`、`ERROR_RECEIVER_INGEST_KEY` |
| Repository secrets | `CLOUDFLARE_ACCOUNT_ID`、`ERROR_RECEIVER_READ_KEY`、`ERROR_RECEIVER_URL` |
| Repository variables | `CLOUDFLARE_DEPLOY` |

## まとめて片付ける

```sh
infra/setup.sh down
```

上の表のものと、データベース、Workerを消す。保存したエラーも消え、元に戻せない。確認で `delete` と入力するまでは何も消さない。

`terraform destroy` を使わないのは、Terraformが管理するのはデータベースだけで、間違って消さないための設定もあるため。

残るのは、CloudflareのアカウントとR2の契約だけ。契約もやめるときは、Cloudflareの画面で解約する。
