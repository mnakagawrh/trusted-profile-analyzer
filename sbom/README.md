# 検証用の SBOM

TPA に取り込んで試すための SBOM です。題材は OWASP Juice Shop（わざと脆弱性を入れてある練習用の Node.js アプリ）の v15.0.0 で、脆弱性が多めに出るよう、少し古いバージョンを選んでいます。

## 作り方

syft（Homebrew の `brew install syft`）で、レジストリから直接イメージを読んで作りました。Docker や podman は不要です。

```bash
syft registry:docker.io/bkimminich/juice-shop:v15.0.0 --platform linux/amd64 \
  -o cyclonedx-json@1.6=juice-shop-v15.0.0.cdx.json
```

`@1.6` は必ず付けてください。syft 1.57 の既定は CycloneDX 1.7 で、TPA 3.1 が対応しているのは 1.3〜1.6 のためです。

中身は 5,551 コンポーネントで、そのうち npm パッケージが 1,983 個、Debian パッケージが 9 個です。残りは PURL のないファイルの情報で、脆弱性の突き合わせには使われません。`jsonwebtoken@0.4.0`、`express-jwt@0.1.3`、`sanitize-html@1.4.2`、`vm2@3.9.17` など、既知の脆弱性があるパッケージが入っています。

## EAP 8.1 の SBOM

RHACS で誤検知が出た EAP 8.1 を TPA でどう見えるか確かめたときの SBOM です。作り方と結果は [../eap-build/README.md](../eap-build/README.md) にまとめています。

- `eap81-update4-check.cdx.json`: RHACS が脆弱性ありと報告した EAP 8.1 Update 4.0 の jar の版（undertow-core 2.3.20.SP4-redhat-00001 など）を手で並べたもの。実物のイメージではありません
- `eap81-runtime-1.0.0.GA-20.1772091447.cdx.json`: EAP 8.1 の runtime イメージそのもの。EAP は入っておらず、RHEL と OpenJDK だけでした
- `eap81-helloworld-latest.cdx.json`: helloworld を S2I でビルドしたアプリケーションイメージ（最新の EAP 8.1）
- `eap81-helloworld-latest-cpe.cdx.json`: 上と同じものに、EAP 8.1 の CPE を付けたもの

## TPA への取り込み

TPA のコンソールの Upload の画面から、ファイルを選ぶのがいちばん簡単です。

API で入れる場合は、`oc login` した状態で次のスクリプトを使います。cli クライアントでトークンを取り、`labels.source=syft` と `labels.image=<値>` のラベルを付けてアップロードします。

```bash
./upload-sbom.sh juice-shop-v15.0.0.cdx.json juice-shop:v15.0.0
```

## 取り込んだ後の確認

TPAは server-trusted-profile-analyzerのRouteでアクセスする。

コンソールのログイン方法は下記
* ユーザ名： `admin`
* パスワード：Keycload管理者のパスワード

不明な場合は oc loginしたあとに下記のコマンドで探す

```bash
oc extract secret/tpa-realm-secrets -n keycloak --keys=admin-password --to=-
```
