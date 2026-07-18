# AWS でフルトンネル VPN を試す（WireGuard on EC2）

「VPNに繋いでもIPが変わらない」現象を、AWS上で再現・回避するための最小構成です。

## 何が起きるか

| 設定 | `AllowedIPs` | IP確認サイトの結果 |
|------|--------------|-------------------|
| フルトンネル（このリポのデフォルト） | `0.0.0.0/0` | **EC2のElastic IPに変わる** |
| スプリットトンネル（比較用） | `10.66.66.0/24` のみ | **元の回線IPのまま** |

接続成功 ≠ IPが変わる。変わるのは「インターネット出口がVPN側になったとき」だけです。

## 構成（使うAWSサービス）

- **CloudFormation** … VPC / EC2 / EIP / SG / IAM を一括作成
- **EC2** (Amazon Linux 2023) … WireGuard サーバー
- **Elastic IP** … 接続後に見える公開IP（固定）
- **IAM + SSM** … SSHなしで `client.conf` を取得
- **VPC** … NAT（MASQUERADE）でクライアント通信を外に出す

※ AWS Client VPN でも同じ「フル/スプリット」の話がありますが、料金が高いのでまずは EC2 + WireGuard で試します。

## 事前準備

1. AWSアカウント
2. 認証情報（例）:

```bash
export AWS_ACCESS_KEY_ID=...
export AWS_SECRET_ACCESS_KEY=...
export AWS_DEFAULT_REGION=ap-northeast-1   # 東京
```

3. 権限の目安: CloudFormation / EC2 / VPC / IAM / SSM / EIP

## デプロイ

```bash
cd aws-vpn
chmod +x deploy.sh destroy.sh
./deploy.sh
```

オプション:

```bash
ALLOWED_CIDR=203.0.113.10/32 STACK_NAME=my-vpn ./deploy.sh
```

成功すると `aws-vpn/out/client.conf` ができます。

## 接続とIP確認

```bash
# Linux
sudo wg-quick up ./out/client.conf
curl https://checkip.amazonaws.com
# → スタックの Elastic IP と同じになればOK

sudo wg-quick down ./out/client.conf
```

スマホは WireGuard 公式アプリに `client.conf` をインポート。

## スプリットトンネルで「IPが変わらない」を再現

インスタンス上の `/etc/wireguard/client-split.conf` を使うと、VPNは繋がるのにWebの出口IPは変わりません。

```bash
aws ssm start-session --target <InstanceId>
# セッション内:
sudo cat /etc/wireguard/client-split.conf
```

## 削除（課金停止）

```bash
./destroy.sh
```

`t3.micro` + EIP 程度でも放置すると料金がかかるので、試したら必ず削除してください。

## トラブル

- **SSMで設定が取れない** … 起動直後は数分待ち。インスタンスに `AmazonSSMManagedInstanceCore` が付いているか確認。
- **IPが変わらない** … クライアントが `client-split.conf` になっていないか、IPv6が回線側に残っていないかを確認。必要なら端末のIPv6を一時OFF。
- **繋がらない** … セキュリティグループの UDP 51820 を、自分のグローバルIP `/32` に絞って再デプロイ。
