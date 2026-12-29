# infra

Cloudflareで動かすものは、すべてTerraform（`main.tf` と `api.tf`）で作り、Terraformで片付ける。

| Terraformが管理するもの | もとになるファイル |
|---|---|
| データベース（D1） | `infra/main.tf`、`infra/api.tf` |
| データベースの中の表 | `error-receiver/migrations/`、`api/migrations/`。表を扱うリソースがないので、`terraform apply` の中からWranglerを呼ぶ |
| Workerの設定、コード、公開 | `infra/main.tf` と `error-receiver/src/`、`infra/api.tf` と `api/src/` |
| 画面 | `infra/api.tf` と `frontend/app/`。APIと同じWorkerに入れる |

`terraform` はGitHub Actionsの「Cloudflare Deploy」が動かす。予定を出し、続けて反映する。

## 変えるとき

上のファイルをPRで変え、`develop` にマージすると、そのまま反映される。何を変えたかは「Cloudflare Deploy」の実行結果に出る。

データベースが消える変更は、反映の前に失敗する。消せるのは、下の `down` だけ。

反映の前に人の承認を挟みたいとき（人が使い始めたときなど）は、GitHubの画面の Settings → Environments → `cloudflare` で「Required reviewers」に承認する人を足す。`setup.sh up` をもう一度動かすと、この設定は外れる。

`terraform_data` やWorkerのバージョンに `delete` と出るのは、新しいものに替えるという意味で、データは消えない。

## CPU時間を測る

無料プランで使えるCPU時間は、1回のリクエストで10ミリ秒まで。公開したAPIと画面を10分間呼び、かかった時間を表にする。画面はWorkerを動かさずに返すので、CPU時間を使わない。

```sh
gh workflow run cloudflare_deploy.yml -f measure=true
```

結果は実行結果のページに出る。測るために作ったユーザーは、終わると消える。

## まとめて作る

先に、画面で次の2つを済ませる。

1. Cloudflareのアカウントを作る
2. [R2の画面](https://dash.cloudflare.com/?to=/:account/r2/overview)で、利用の手続きをする。[無料枠で使う場合も要る](https://developers.cloudflare.com/r2/get-started/)

あとは、ターミナルで次を動かす。

```sh
infra/setup.sh up
```

1. ブラウザが開くので、Cloudflareの操作を許可する
2. Terraformを動かすための準備が済み、`terraform apply` が始まる
3. `完了` と出れば終わり

途中で止まったら、出ている理由を直して、もう一度動かす。すでにあるものは使い、トークンと鍵は新しいものに替える。

動かすのは人が行う。動いている間はCloudflareにログインしているので、AIには任せない。ログインは、使い終わるとすぐに終了する。

## まとめて片付ける

```sh
infra/setup.sh down
```

1. 確認で `delete` と入力する。ここまでは何も消えない
2. `terraform destroy` が動き、Workerとデータベースが、保存したエラーやユーザーごと消える
3. ブラウザでCloudflareの操作を許可すると、`up` で準備したものも消える

残るのは、CloudflareのアカウントとR2の契約だけ。契約もやめるときは、Cloudflareの画面で解約する。

## Terraformの外にあるもの

Terraformが動く前に要るものは、Terraformでは作れない。`setup.sh` が作り、消す。

| もの | 名前 |
|---|---|
| Terraformの記録（state）を置くR2のバケット | `sabo-learn-tfstate` |
| 予定を出すトークン（読み取りだけ） | `sabo-learn-plan`：D1、Workers R2 Storage、Workers ScriptsのRead |
| 反映するトークン | `sabo-learn-deploy`：同じ3つのWrite |
| environment | `cloudflare-plan`、`cloudflare`。どちらも `develop` だけで使える |
| environmentのsecrets | `CLOUDFLARE_READ_TOKEN`、`CLOUDFLARE_API_TOKEN` |
| Repository secrets | `CLOUDFLARE_ACCOUNT_ID`、`ERROR_RECEIVER_READ_KEY`、`ERROR_RECEIVER_URL` |
| Repository variables | `ERROR_RECEIVER_READ_KEY_SHA256`、`CLOUDFLARE_DEPLOY` |

次の1つは、`setup.sh` では作れない。GitHubの画面か `gh variable set GOOGLE_CLIENT_ID` で登録する。

| もの | 名前 |
|---|---|
| GoogleのクライアントID（公開してよい値）。ないと、APIはログインをすべて拒む | Repository variables の `GOOGLE_CLIENT_ID` |

- stateには値がそのまま残るので、トークンと鍵はTerraformに渡さない。Workerに渡すのは鍵のハッシュで、Workerは届いた鍵のハッシュと比べる
- トークンの期限は1年。切れる前にもう一度 `up` を動かす
