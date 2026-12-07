# Trusted Profile Analyzer（TPA）とは何か、動かすには何が要るか

Field Sourced Contents（FSC）で TPA の検証環境を作る前に、TPA の中身と必要な構成を整理したメモです。
2026年12月時点の製品ドキュメントをもとにしています。最初は 2.2 のドキュメントで整理しましたが、現在の最新は 3.1（Operator は 3.1.2）でした。構築も 3.1 で行います。3.1 のデプロイ要件（OpenShift 4.17 以上、PostgreSQL、S3、OIDC）は 2.2 とほぼ同じなので、以下の内容はそのまま当てはまります。

## 1. TPA は何をする製品か

TPA はソフトウェアの部品表（SBOM）と脆弱性情報を集めて、「自分たちのソフトウェアにどんな部品が入っていて、そのうちどれに既知の脆弱性があるか」を横断的に調べるための製品です。ソフトウェアサプライチェーンセキュリティの製品群のひとつで、アップストリームは [Trustify](https://github.com/trustification/trustify) というプロジェクトです。

扱う情報は大きく2種類あります。

- SBOM。アプリやコンテナイメージに含まれるパッケージの一覧です。CycloneDX（1.3〜1.6）と SPDX（2.2、2.3）に対応しています。SBOM 自体は TPA が作るのではなく、syft やビルドパイプラインなど別の道具で作ったものを取り込みます
- 脆弱性・アドバイザリ情報。CVE リスト、GitHub Advisory Database（OSV 形式）、Red Hat の CSAF/VEX などです。TPA の「インポーター」が定期的に外部から取り込みます

この2つを PURL（パッケージの識別子）で突き合わせることで、Web UI や REST API から次のようなことができるようになります。

- SBOM ごとに、影響を受ける CVE とその深刻度を確認する
- 逆に、ある CVE やパッケージがどの SBOM（どの製品）に入っているかを探す
- ライセンス情報を確認する

ドキュメントの既知の問題として、PURL の qualifier（ディストリビューションやアーキテクチャ）を見ずに突き合わせるため、誤検知が出ることがあると書かれています。検証で数字を見せる場合は、この点を前提にしておいたほうが良いと思います。

なお TPA 1.x は AMQ Streams（Kafka）や SQS が必要な重い構成でしたが、2.x ではそれらが不要になり、かなりシンプルになっています。ネットで古い記事を見るときは 1.x の話かどうかに注意してください。

3.1 では Exploit Intelligence が正式提供になりました。LLM を使って、検出された CVE が実際にアプリから到達・悪用できるかを分析し、その結果を VEX として出す機能です。動かすには LLM のエンドポイントなどを別途用意する必要があります。今回の最初の検証では使いませんが、Demo Platform の LiteMaaS と組み合わせて試す余地はありそうです。

## 2. TPA 自体の構成

TPA 本体は OpenShift 上で動くアプリケーションで、外部に次の3つを必要とします。TPA はこれらを自前では持たないため、別に用意する必要があります。

```mermaid
flowchart LR
    user[利用者 ブラウザ / CLI] -->|HTTPS Route| server
    subgraph tpa[TPA namespace]
        server[TPA server<br/>UI + REST API]
        importer[importer<br/>定期取り込み]
        jobs[DB 作成 / マイグレーション Job]
    end
    server --> pg[(PostgreSQL)]
    importer --> pg
    jobs --> pg
    server --> s3[(S3 互換オブジェクトストレージ)]
    importer --> s3
    server -.トークン検証.-> oidc[OIDC プロバイダ<br/>Red Hat build of Keycloak 等]
    user -.ログイン.-> oidc
    importer -->|インターネット| feeds[CVE / OSV / Red Hat CSAF]
```

| 外部依存 | 用途 | 製品ドキュメント上の選択肢 |
|---|---|---|
| PostgreSQL | SBOM の解析結果、アドバイザリ、突き合わせ結果 | PostgreSQL、または Amazon RDS |
| S3 互換ストレージ | 取り込んだ SBOM / アドバイザリの原本 | OpenShift Data Foundation（ODF）、または Amazon S3 |
| OIDC プロバイダ | UI ログインと API 認証 | Red Hat SSO（Keycloak）、または Amazon Cognito（Entra ID も 2.2 で修正が入っている） |

細かい点ですが、後で効いてくるものを書いておきます。

- PostgreSQL は一般ユーザーと管理者ユーザーの2つの認証情報を Secret で渡します。管理者のほうは DB の作成とスキーマのマイグレーションに使われます。テンプレートでは `sslMode: require` なので、TLS で接続できる DB が必要です
- S3 はバケット（`trustify-<任意ID>` という名前の例になっている）を事前に作っておき、アクセスキーを Secret で渡します。バージョニングは無効にしておくよう書かれています
- OIDC にはクライアントを2つ作ります。UI 用の `frontend`（public クライアント）と、CLI や自動化用の `cli`（シークレットを持つ confidential クライアント）です。権限はスコープ（`read:document`、`create:document` など）で制御するはずですが、具体的な名前と割り当て方は構築時に確認が必要です
- 公開されている証明書で HTTPS を提供できる Ingress が前提です。ブラウザが OIDC とやり取りするため、自己署名証明書だとつまずきやすいと思います

## 3. インストール方法

OpenShift には2通りの入れ方があります（RHEL には Ansible collection で入れる方法もありますが、今回は対象外とします）。

- Operator（OLM）。OperatorHub で "Red Hat Trusted Profile Analyzer" を入れ、`TrustedProfileAnalyzer` カスタムリソースを作ります。2.1 までは Technology Preview でしたが、2.2 で正式サポートになりました。3.1 の Operator は自分の namespace だけを見る作り（OwnNamespace）なので、TPA と同じ namespace に入れます。CR の `spec` には、Helm の values と同じ書き方で OIDC、ストレージ、インポーターの設定を書きます
- Helm チャート。`https://charts.openshift.io/` の `redhat-trusted-profile-analyzer` チャートを、values ファイル（本体用とインポーター用の2つ）を渡して `helm upgrade --install` します。Helm 3.17 以上が必要です

どちらも、前提となる PostgreSQL、S3、OIDC を先に用意し、Secret を作ってから TPA を入れる順番は同じです。

FSC は ArgoCD で「Operator の Subscription → CR」を sync-wave で順に流す作りなので、Operator 方式のほうが既存サンプル（rhsc2025-env など）と同じ形で書けて素直だと考えています。Helm チャートを ArgoCD の Application から直接参照するやり方もとれそうですが、ドキュメントに OpenShift コンソールからの Helm インストールでスキーマ検証に失敗する既知の問題があり、ArgoCD 経由でも同じことが起きないかは試してみないとわかりません。

## 4. リソースの目安

ドキュメントの初期値は、TPA 本体で 4 CPU、メモリ 8 GB、DB 用ストレージ 45 GB、オブジェクト用ストレージ 45 GB です。これに Keycloak、PostgreSQL、オブジェクトストレージの分が上乗せになります。

注意したいのはインポーターです。デフォルトで有効なのは CVE リストと GitHub Advisory Database で、どちらも GitHub 上の大きなリポジトリを取ってきて全件取り込みます。初回の取り込みにはかなり時間がかかり（数時間単位になるはず）、DB もそれなりに使います。検証環境では、払い出し直後にはまだデータが揃っていない前提でスケジュールを考えたほうが良いです。Red Hat の SBOM と CSAF のインポーターはデフォルトで無効です。

今回はアプリケーションコンテナの SBOM をチェックするのが目的なので、インポーターは次のように考えています。

- CVE リストと GitHub Advisory Database はデフォルトどおり有効にします。アプリが使っているライブラリ（npm、Maven、PyPI など）の脆弱性は、主に GitHub Advisory Database（OSV）で突き合わせることになるはずです
- コンテナのベースイメージが UBI など RHEL 系なら、Red Hat CSAF も有効にしたほうが良いと思います。OS の RPM パッケージの脆弱性は、Red Hat のアドバイザリがないと突き合わせにくいためです。ただし取り込み量はさらに増えます
- Red Hat SBOM と Quay のインポーターは今回の目的には関係ないので、無効のままにします

## 5. Demo Platform（FSC）で作るときの構成案

### カタログアイテムからわかったこと

払い出し画面の説明（Field Sourced Content - OpenShift）から、次のことがわかりました。

- OpenShift は 4.20、4.21、4.22 から選べます。TPA のライフサイクルのページでは、TPA 2.2 のサポート対象は 4.16〜4.20 となっています。3.1 はまだページに載っていませんが、2.2 と範囲が重なる 4.20 を選ぶのが無難だと考えています
- 基盤は CNV（OpenShift Virtualization 上のクラスタ）、AWS、Azure から選べます。CNV がいちばん安くて速く（multi-node で 15 分程度）、AWS は 60 分以上かかります
- クラスタには必ず認証基盤として RHBK（Red Hat build of Keycloak）が入り、その URL と管理者の認証情報が Helm の values に渡されます。TPA の OIDC はこれを使えるので、Keycloak を自前で立てる必要はなくなりました
- base workloads（Virtualization、OpenShift AI、AAP）は TPA には不要なので、チェックなしで良いです
- AWS を選んで Open Environment を有効にすると、AWS アカウントの認証情報がもらえます
- Auto-Stop が 6 時間、Auto-Destroy が 48 時間になっています

Shared Clusters と Dedicated Clusters の2種類があり、Shared のほうは参加者（user1、user2…）にクラスタ管理者権限が付きません。TPA は1つのインスタンスを Keycloak のログインで共有して使うものなので、参加者がそれぞれ TPA を持つ必要はなく、Shared で足りると考えています。Operator のインストールは ArgoCD が行うため、参加者に管理者権限がなくても問題ないはずです（rhsc2025-env なども Operator を入れているので、同じ仕組みで動くと思いますが、どちらのカタログで作られたものかは確認していません）。

今回は自分で動かしてみる段階で、触るのは1名だけです。そのため User Count は 0 にして（払い出し時に渡される管理者ユーザーだけで足りるため）、Showroom も入れません。

### 構成案

上の3つの外部依存を、次のように用意する形を考えています。

| 必要なもの | Demo Platform での用意の仕方（案） |
|---|---|
| OpenShift | CNV、multi-node、4.20。base workloads はなし |
| OIDC | クラスタに最初から入っている RHBK に、TPA 用の Realm（`tpa`）を `KeycloakRealmImport` で追加し、2つのクライアントとユーザー1名を定義する |
| PostgreSQL | rhsc2025-env と同じく CloudNativePG（`postgres-cluster` コンポーネント）を流用 |
| S3 | ODF の Multicloud Object Gateway（MCG）だけを入れて ObjectBucketClaim でバケットを作る。動かなければ PVC への保存（filesystem）に切り替える |
| TPA | TPA Operator と `TrustedProfileAnalyzer` CR |

それぞれ少し補足します。

OIDC は、既存の RHBK に Realm を足す形になります。RHBK を入れているのは AgnosticD の `ocp4_workload_authentication_keycloak` ロールで、ソースのデフォルト値を見ると、namespace は `keycloak`、Keycloak CR の名前は `keycloak`、ホストは `sso.<クラスタのドメイン>` です。このロール自身も `KeycloakRealmImport` で `sso` という Realm（user1…と admin が入っている）を作っています。なので、TPA 用には同じ namespace に `keycloakCRName: keycloak` を指定した `KeycloakRealmImport` を別名の Realm（たとえば `tpa`）で作れば、ぶつからずに足せるはずです。カタログ側でデフォルト値を上書きしている可能性はあるので、払い出したときに実物を確認します。

Realm の分け方は2通りあります。TPA 用の Realm を新しく作るか、既存の `sso` Realm に TPA のクライアントを足すかです。`sso` に足せばワークショップの user1… がそのまま TPA にログインできますが、`KeycloakRealmImport` は Realm を新規作成するだけで、既存の Realm は変更できません。そのため、kcadm などを使う Job が必要になります（同じことを試した事例でも kcadm で対応していました）。試用でユーザーが数人なら、別の Realm を作ってユーザーもそこに定義するほうが、GitOps で素直に書けると思います。

基盤は CNV の multi-node で十分と考えています。SNO だと、TPA 本体（4 CPU / 8 GB）に PostgreSQL や MCG まで1台に載ることになり、少し窮屈だと思います。CNV ではワーカーの台数、CPU、メモリを指定できるので、ワーカー3台で合計 24 vCPU / 64 GB くらいあれば余裕があるはずですが、実際に入れてみて調整します。

PostgreSQL は、CloudNativePG なら TLS が標準で有効なので `sslMode: require` を満たせるはずです。管理者用の認証情報は、CNPG のスーパーユーザー Secret（`enableSuperuserAccess` を有効にしたときに作られるもの）を使う形になると思います。CloudNativePG はコミュニティ版なので、サポートの観点では本番向けの構成ではありません。今回は試用なので問題ないと考えています。

S3 はいちばん悩ましいところです。ODF をフルで入れると、ストレージノード3台分（1台あたり 10 CPU / 24 GB 程度）が必要になり、検証環境には重すぎます。MCG だけのスタンドアロン構成なら軽く、ドキュメントの「ODF を使う」という条件にも沿えるので、まずはこれを考えています（MCG はクラスタのデフォルト StorageClass の PV を裏側に使う構成にします）。MCG がうまく動かなかったときの代わりは、当初 MinIO を考えていました。ただ、TPA の製品チャートを読むと、S3 の代わりに PVC（filesystem）へ保存する設定にも対応していたので、そちらを使います。追加のコンポーネントが要らず、values の切り替えだけで済むためです（製品ドキュメントには載っていない構成なので、あくまで検証用です）。AWS で Open Environment を有効にすれば Amazon S3 をそのまま使えますが、払い出しが遅く費用も高いので、S3 のためだけに AWS を選ぶほどではないと思います。

TPA の Secret（DB、S3、OIDC クライアントシークレット）は、どれも他のコンポーネントが作った値に依存します。GitOps では、これらを順番にどう受け渡すか（Job で値をコピーするのか、決め打ちのパスワードを使うのか）を Helm 化のときに決める必要があります。FSC の注意事項どおり、パスワードを Git に置かない形にしたいです。

構築の順番は、次のようになると考えています。

1. Operator 群（CloudNativePG、ODF、TPA）の Subscription
2. 既存の RHBK への Realm 追加（クライアント、ユーザー）、PostgreSQL クラスタ、バケット
3. TPA 用の Secret
4. `TrustedProfileAnalyzer` CR
5. （必要なら）サンプル SBOM の投入と Showroom のガイド

## 6. 使う側に必要なもの

今回試したいのは、アプリケーションコンテナの SBOM を TPA でチェックする流れです。

1. コンテナイメージから SBOM を作る
2. TPA に取り込む（UI からアップロード、または API）
3. TPA の画面で、その SBOM に含まれるパッケージと、影響する脆弱性を確認する

SBOM を作るには syft が手軽です。手元の PC に入れて、`syft <イメージ名> -o cyclonedx-json` のようにイメージを指定すれば、CycloneDX 形式の SBOM が出力されます。TPA は SPDX にも対応していますが、CycloneDX で揃えておけば迷わないと思います。最初の題材は OWASP Juice Shop（`docker.io/bkimminich/juice-shop`）にしようと考えています。わざと脆弱性を入れてある練習用の Node.js アプリで、npm の依存ライブラリに既知の脆弱性がたくさん含まれているため、画面に結果が出やすいはずです。ベースイメージも RHEL 系ではないので、Red Hat CSAF のインポーターなしで試せます。脆弱性がより多く出るよう、少し古いタグを使います。
慣れてきたら、UBI ベースのイメージで Red Hat CSAF を有効にして試すのが、次の段階として良いと思います。

API から取り込む場合は、`cli` クライアントのクライアントシークレットでトークンを取り、REST API に SBOM を POST します。1名で試す段階なら、まずは UI からのアップロードで十分です。

ドキュメントの既知の問題（1章）のとおり、PURL の qualifier を見ずに突き合わせるため、OS パッケージでは誤検知が出ることがあります。結果を見るときは、この点を前提にしておく必要があります。

Trusted Artifact Signer や Konflux など、周辺製品との連携は今回の試用の範囲外として考えていません。

## 7. 構築前に確認したいこと

OpenShift のバージョンは 4.20 に決まりました（TPA 2.2 のサポート範囲で、3.1 とも重なるはずの版）。Keycloak も、RHBK が `keycloak` namespace に入ることがわかっています。残りは解決の仕方で分かれます。

空のクラスタを1回払い出して確認するもの（CNV、multi-node、4.20、base workloads なし、GitOps リポジトリなし）

- デフォルトの StorageClass
- Ingress の証明書が公開 CA のものか
- クラスタからインターネット（GitHub、access.redhat.com）に出られるか。インポーターが使います
- RHBK の namespace、CR 名、Realm 名がソースのデフォルト値どおりか

次のものは決まりました。

- 試用の期間は別途調整する。ただ、作り直すたびにインポーターの初回取り込みが走るので、データが揃うまでの待ち時間は見込んでおく
- 目的はアプリケーションコンテナの SBOM のチェック（インポーターの考え方は4章、試す流れは6章）
- 触るのは1名だけ。User Count は 0、Showroom はなし
- オブジェクトストレージは MCG で進め、動かなければ PVC への保存（filesystem）に切り替える
- Keycloak は TPA 用の Realm（`tpa`）を別に作る

- 最初の題材は OWASP Juice Shop。Red Hat CSAF のインポーターは最初は無効にする

空のクラスタは別に払い出さず、最初の Helm で環境を作るときに上の項目をあわせて確かめます。そのため Helm は、StorageClass を指定せずデフォルトを使うなど、確認前の項目に依存しない書き方にしておきます。

## 参考

- [Red Hat Trusted Profile Analyzer 2 Deployment Guide](https://docs.redhat.com/en/documentation/red_hat_trusted_profile_analyzer/2/html-single/deployment_guide/index)
- [Red Hat Trusted Profile Analyzer 3.1 のドキュメント（Release Notes、Deployment Guide）](https://docs.redhat.com/en/documentation/red_hat_trusted_profile_analyzer/3.1)
- [trusted-profile-analyzer-operator](https://github.com/trustification/trusted-profile-analyzer-operator)
- [Red Hat Trusted Profile Analyzer 2.2 Release Notes](https://docs.redhat.com/en/documentation/red_hat_trusted_profile_analyzer/2.2/pdf/release_notes/Red_Hat_Trusted_Profile_Analyzer-2.2-Release_Notes-en-US.pdf)
- [Red Hat Trusted Profile Analyzer Life Cycle（サポート対象の OpenShift バージョン）](https://access.redhat.com/support/policy/updates/rhta)
- [rhpds/core_workloads（`ocp4_workload_authentication_keycloak`、`ocp4_workload_field_content` ロール）](https://github.com/rhpds/core_workloads)
- [Red Hat Trusted Profile Analyzer 2.1 Release Notes](https://docs.redhat.com/en/documentation/red_hat_trusted_profile_analyzer/2.1/pdf/release_notes/Red_Hat_Trusted_Profile_Analyzer-2.1-Release_Notes-en-US.pdf)
- [Red Hat Trusted Profile Analyzer（Red Hat Developer）](https://developers.redhat.com/products/trusted-profile-analyzer)
- [trustification/trusted-profile-analyzer-ansible（RHEL 向け）](https://github.com/trustification/trusted-profile-analyzer-ansible)
