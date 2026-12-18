# EAP 8.1 のアプリケーションイメージを作って TPA に入れる

RHACS で誤検知が出た EAP 8.1 のイメージを TPA に入れたらどう見えるかを確かめるため、EAP 8.1 のアプリケーションイメージを実際に作ったときの手順です。

`eap81-openjdk17-runtime-openshift-rhel9` のイメージ自体には EAP が入っていません（中身は RHEL と OpenJDK だけ）。EAP 8 では、builder イメージがビルドのときに Galleon で EAP サーバーを組み立て、それを runtime イメージに載せるので、その流れを再現しています。

アプリは Red Hat の公式サンプル [jboss-eap-quickstarts](https://github.com/jboss-developer/jboss-eap-quickstarts) の `8.1.x` ブランチにある `helloworld` です。ソースはクラスタのビルドが GitHub から直接取ってくるので、手元には置いていません。

## ビルド

```bash
oc new-project eap-build
oc apply -n eap-build -f buildconfig.yaml

# 1段目: EAP サーバーの組み立て（10 分くらい）
oc start-build eap81-helloworld-build-artifacts -n eap-build --follow

# 2段目: runtime イメージに載せる
oc start-build eap81-helloworld -n eap-build --follow
```

helloworld の pom は EAP 8.1 のチャネルを版の指定なしで使うので、その時点で最新の EAP 8.1 が組み立てられます（2026-12-18 に作ったときは `eap-8.1:1.9.1.GA`、undertow-core は 2.3.26.SP3）。RHACS で誤検知が出た EAP 8.1 Update 4.0 を再現したいときは、pom のチャネルに版を指定する必要があり、ここはまだ試していません。

また、helloworld が組み立てるのは `cloud-server` レイヤーだけの EAP なので、フル構成の EAP とは入っている部品が違います（h2 や netty-codec-http2 は入りません）。

## SBOM の作成

クラスタの設定を変えずに済むよう、内部レジストリには port-forward でつなぎ、`oc` のトークンで認証して syft にかけます。

```bash
oc port-forward -n openshift-image-registry svc/image-registry 15000:5000 &

IMAGE=$(oc get istag eap81-helloworld:latest -n eap-build -o jsonpath='{.image.metadata.name}')

SYFT_REGISTRY_INSECURE_SKIP_TLS_VERIFY=true \
SYFT_REGISTRY_AUTH_AUTHORITY=localhost:15000 \
SYFT_REGISTRY_AUTH_USERNAME="$(oc whoami)" \
SYFT_REGISTRY_AUTH_PASSWORD="$(oc whoami -t)" \
syft registry:localhost:15000/eap-build/eap81-helloworld@${IMAGE} --platform linux/amd64 \
  -o cyclonedx-json@1.6=../sbom/eap81-helloworld-latest.cdx.json

kill %1
```

## 製品の CPE を付ける

CPE を付けない SBOM だと、TPA は Red Hat の判定を製品で絞らずに当てはめるので、Quarkus や Camel など EAP 以外の製品の「affected」が混ざります。SBOM の `metadata.component` に EAP の CPE を入れると、EAP についての判定だけに絞られます。Red Hat の CSAF で EAP 8.1 に使われている CPE は `cpe:/a:redhat:jboss_enterprise_application_platform::el7` です（EAP は zip 配布の製品ですが、CSAF の表記がこうなっています）。

```bash
cd ../sbom
jq --arg u "$(uuidgen | tr A-Z a-z)" \
  '.metadata.component.cpe = "cpe:/a:redhat:jboss_enterprise_application_platform::el7"
   | .metadata.component.name = "eap81-helloworld-latest-with-cpe"
   | .serialNumber = "urn:uuid:" + $u' \
  eap81-helloworld-latest.cdx.json > eap81-helloworld-latest-cpe.cdx.json
```

ただし CPE は1つしか入れられないので、OS（RHEL 9）の RPM についての Red Hat の判定まで消えてしまいます。

## TPA への取り込み

```bash
cd ../sbom
./upload-sbom.sh eap81-helloworld-latest.cdx.json eap81-helloworld-latest
./upload-sbom.sh eap81-helloworld-latest-cpe.cdx.json eap81-helloworld-latest-cpe
```

2026-12-18 に試したときの結果（パッケージと CVE の組み合わせの数）は次のとおりです。

| SBOM | GitHub 由来（maven） | Red Hat 由来（maven） | Red Hat 由来（RPM） |
|---|---|---|---|
| CPE なし | 3 | 45 | 782 |
| EAP 8.1 の CPE あり | 3 | 0 | 0 |

CPE なしの Red Hat 由来の検知は、どれも EAP 以外の製品か RHEL 10 についての判定でした。

## 後片付け

```bash
oc delete project eap-build
```
