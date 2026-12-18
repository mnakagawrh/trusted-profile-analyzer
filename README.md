# Trusted Profile Analyzer 検証環境（Field Sourced Content）

Red Hat Demo Platform の Field Sourced Content で、Trusted Profile Analyzer（TPA）3.1 の検証環境を作るための Helm チャートです。
TPA の構成や、なぜこの構成にしたかの経緯は [tpa-overview.md](tpa-overview.md) にまとめています。

## TPA とは

TPA は、ソフトウェアの部品表（SBOM）と脆弱性情報を集めて、「どのソフトウェアにどんな部品が入っていて、そのうちどれに既知の脆弱性があるか」を調べるための製品です。アップストリームは [Trustify](https://github.com/guacsec/trustify) です。

TPA 自身はイメージやソースコードをスキャンしません。syft などの別のツールで作った SBOM（CycloneDX 1.3〜1.6、SPDX 2.2 / 2.3）を取り込み、それを外部から取り込んだ脆弱性情報と、パッケージの識別子（PURL）で突き合わせます。そのため、チェックできるのは SBOM があるものだけです。自社のアプリやコンテナイメージは SBOM を作れば見られますし、Red Hat 製品は Red Hat が公開している SBOM を取り込めば見られます。

脆弱性情報は、importer が外部のデータを定期的に取り込み、TPA の PostgreSQL に貯めます。チェックのたびに外部へ問い合わせるわけではありません。取り込み元には次のものがあります。

- GitHub Advisory Database。npm、Maven、PyPI、Go などのライブラリの脆弱性（この環境で有効）
- CVE リスト。CVE の説明や深刻度（CVSS）（この環境で有効）
- Red Hat CSAF / VEX と Red Hat 製品の SBOM。Red Hat 製品や RPM パッケージに影響するかどうか（この環境で有効。Red Hat の SBOM は、製品ドキュメントにある `beta` の URL が 404 になっていたので、今の公開場所の `https://security.access.redhat.com/data/sbom/v1/` から取り込んでいます）

画面（Web コンソール）と REST API で、次のようなことができます。

- SBOM ごとに、含まれるパッケージと、影響する脆弱性の一覧を見る
- 逆に、ある CVE やパッケージが、どの SBOM に入っているかを探す
- ライセンスの情報を見る

3.1 では、LLM を使って脆弱性が実際に悪用できるかを分析する Exploit Intelligence も入りましたが、この環境では使っていません。

Debian の deb パッケージの脆弱性は、取り込み元がないため出てきません。RPM は Red Hat CSAF で見られるはずです。深刻度のスコアは CVE リストの取り込みが終わるまで空のままで、全件が揃うまでには半日以上かかります。

## このチャートで入るもの

払い出しが終わると、ArgoCD が次のものを順に入れます。

- CloudNativePG Operator と、TPA 用の PostgreSQL（`trusted-profile-analyzer` namespace）
- ODF Operator と、Multicloud Object Gateway（MCG）だけの StorageCluster、TPA 用のバケット
- RHDP が入れた Keycloak（RHBK）への、TPA 用 Realm（`tpa`）の追加
- TPA Operator と TrustedProfileAnalyzer CR

```
helm/
├── values.yaml                 # ここで有効・無効や設定を切り替える
├── templates/applications.yaml # コンポーネントごとに ArgoCD Application を作る
└── components/
    ├── operator/               # OperatorGroup + Subscription（汎用）
    ├── mcg/                    # MCG standalone の StorageCluster
    ├── tpa-realm/              # KeycloakRealmImport（tpa Realm）
    └── tpa/                    # PostgreSQL、バケット、TrustedProfileAnalyzer CR
```

## 払い出し前の準備

リポジトリは https://github.com/mnakagawrh/trusted-profile-analyzer です。private にする場合は、払い出し時にアクセストークンを渡します。

`helm/values.yaml` の `gitops.repoUrl` もこのリポジトリにしてあります（RHDP が注入する値が優先されるので、別のリポジトリにコピーしたときも動くはずですが、書き換えておくのが確実です）。

## 払い出し時の設定

カタログは Field Sourced Content - OpenShift (Shared Clusters) を使います。

- クラウド: AWS（2026年12月時点では CNV のリソースが逼迫しているため、AWS を勧められています）
- 構成: SNO で動作を確認しました（32 コア / 128 GB のノード1台）。TPA の server と importer だけで 8 GB ずつ要求するので、multi-node にする場合も合計 24 vCPU / 64 GB くらいはあったほうが良いです
- OpenShift: 4.20
- base workloads: すべてチェックなし
- User Count: 0
- Existing GitOps Repo?: チェックして、リポジトリの URL、revision（`main`）、GitOps Path に `helm` を入れる
- Deploy Showroom?: チェックなし

## 払い出し後の確認

払い出し自体は ArgoCD の Application を作った時点で終わるので、そこから TPA が動くまでには少し時間がかかります（Operator のインストールと DB の初期化で、15〜30 分くらいのはずです）。

ArgoCD（openshift-gitops）で、`field-content-*` の Application が Synced / Healthy になっていくのを見るのがわかりやすいです。CLI なら次のように確認できます。

```bash
oc get applications -n openshift-gitops
oc get pods -n trusted-profile-analyzer
oc get trustedprofileanalyzer -n trusted-profile-analyzer
```

TPA のコンソールは `https://server-trusted-profile-analyzer.<クラスタのドメイン>` です。RHDP の画面のユーザー情報にも URL を出すようにしています。

ログインは `tpa` Realm の `admin` ユーザーで、パスワードは RHDP から渡される Keycloak 管理者のパスワードと同じにしています。忘れたときは次のコマンドで確認できます。

```bash
oc extract secret/tpa-realm-secrets -n keycloak --keys=admin-password --to=-
```

脆弱性データの初回取り込みは、TPA が起動してから始まります。最初の構築では CVE リストも取り込んでいましたが、約 44 万件あり、2 時間で 16% しか進みませんでした（残りの見込みは 11 時間）。そのため、GitHub Advisory Database はレビュー済みのもの（`advisories/github-reviewed`）だけにし、importer の同時実行数を 4 にしています。CVE リストに時間がかかっても、GitHub Advisory Database は並行して取り込まれるので、ライブラリの脆弱性は 1 時間ほどで見られるようになります。取り込みの状況は、TPA コンソールの Importers の画面か、importer の Pod のログで見られます。

## 設定の切り替え

`helm/values.yaml` でよく触りそうなものです。

- `components.tpa.storage.type`: `mcg`（既定）か `filesystem`。MCG がうまく動かないときは `filesystem` にして、`operators.odf.enabled` と `components.mcg.enabled` を `false` にすれば、ODF なしで TPA の PVC にデータを保存します。製品のチャートは対応していますが、製品ドキュメントには載っていない構成です
- `components.tpa.importers`: 取り込むデータの選択。今は CVE リスト、GitHub Advisory Database、Red Hat CSAF、Red Hat SBOM をすべて有効にしています。画面で importer を有効・無効にした場合も、ここを合わせておかないと、次に設定を push したときに values の内容へ戻ります。同時に取り込む数は `components.tpa.importerConcurrency`（既定は 4）で変えられます。

  importer の設定は、TrustedProfileAnalyzer CR ではなく、`components/tpa/templates/importers.yaml` の Job が DB に書き込んでいます。CR で設定すると、最初の1回は反映されますが、その後の変更が反映されないためです（Operator は Deployment などが変わったときしか更新をかけず、importer の設定はその更新時に走る Job でしか書き込まれません）。この Job は、中身が変わった importer だけを更新するので、実行中の取り込みを無駄に中断することはありません
- `components.tpa.oidc.insecure`: Ingress の証明書が自己署名で、TPA から Keycloak への接続が証明書エラーになるときだけ `true` にします

## 最初の構築で確かめること

手元では `helm template` での描画、TPA の製品チャート（3.1.1）での values の検証、ローカルの Keycloak 26.2 への Realm 定義の読み込みとトークンの確認までは済ませています。実際のクラスタではまだ動かしていないので、次の点は最初の構築で確認が必要です。

- TPA Operator のチャネル名（`stable-v3` にしていますが、カタログ上の名前と合っているか）
- RHBK の Operator が KeycloakRealmImport の `placeholders` に対応しているか（Keycloak 26.2 なら対応しているはずです）
- RHDP が `keycloak.adminPassword` を注入しているか。入っていないと `field-content-tpa-realm` の描画が止まります
- ODF 4.20 で、StorageCluster だけで MCG standalone ができるか（StorageSystem が要る場合は `components.mcg.createStorageSystem: true`）
- Ingress の証明書が公開 CA のものか（ブラウザの警告と、TPA から Keycloak への接続に関わります）
- デフォルトの StorageClass に、DB（150 GiB）、importer の作業領域（32 GiB）、MCG の分の容量があるか。DB は当初 45 GiB にしていましたが、Red Hat CSAF の取り込みの途中で満杯になったため広げました

## 参考

- [Red Hat Trusted Profile Analyzer 3.1 のドキュメント](https://docs.redhat.com/en/documentation/red_hat_trusted_profile_analyzer/3.1)
- [trusted-profile-analyzer-operator](https://github.com/trustification/trusted-profile-analyzer-operator)（CR の spec は同梱の Helm チャートの values と同じ形）
- [rhpds/core_workloads](https://github.com/rhpds/core_workloads)（`ocp4_workload_field_content`、`ocp4_workload_authentication_keycloak`）
