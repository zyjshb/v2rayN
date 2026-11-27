# 📘 Hysteria 2 节点一键转换 Clash Verge 配置文件教程 (v4.0)

> 💡 **如果您使用的是本项目 v4.0 安装脚本**：无需手动改模板！直接在服务器执行 **`v2rayn clash`** 即可直接输出填好真实密钥、SHA-256 指纹、随机控制密钥 (`secret`) 与自动故障回退的成品 YAML。  
> 如果您是手动基于 `hy2://` 链接配置客户端，请按下方 30 秒指南套用通用模板。

---

## 一、速查对照表（拆解 `hy2://` 链接）

假设你的节点链接长这样：

```text
hy2://mypassword123@45.76.120.88:57149?insecure=1&pinSHA256=a1b2c3...64位指纹...&sni=www.microsoft.com&mport=20000-50000#MyTokyoNode
```

逐段拆解与 Clash YAML 字段对应关系如下：

| `hy2://` 链接中的片段 | 代表含义 | 对应 Clash YAML 字段 | 填写示例 |
| :--- | :--- | :--- | :--- |
| `mypassword123` | 连接认证密码 | `password:` | `"mypassword123"` （保留英文双引号） |
| `45.76.120.88` | 服务器 IP 或域名 | `server:` | `45.76.120.88` |
| `57149` | 服务器主端口号 | `port:` | `57149` |
| `mport=20000-50000` | UDP 端口跳跃范围（可选） | `ports:` | `20000-50000`（需取消 `#` 注释） |
| `sni=www.microsoft.com` | TLS 伪装域名 | `sni:` | `www.microsoft.com` |
| `pinSHA256=...` | 自签证书 SHA-256 指纹 | `fingerprint:` | 填入 64 位十六进制指纹，且 `skip-cert-verify: false` |
| `insecure=0` | 权威 CA 证书（如 ACME） | `skip-cert-verify:` | `false`（并删除 `fingerprint:` 行） |
| `#MyTokyoNode` | 节点备注名 | `name:` | `"⚡ 东京-Hysteria2"` |

> ⚠️ **安全提示**：
> - **强烈建议开启指纹固定或 ACME 真证书**，不要在没有 `fingerprint` 的情况下盲目使用 `skip-cert-verify: true`，否则中间人可劫持流量并窃取密码。
> - 若你的旧链接只有 `insecure=1` 且没有 `pinSHA256=`，临时使用时才将 `skip-cert-verify:` 改为 `true` 并删去 `fingerprint:` 行。

---

## 二、修改模板操作步骤（只需 3 步）

### 第一步：获取通用模板文件
在仓库根目录下找到：**`clash_hysteria2_template.yaml`** *(建议复制一份并重命名为 `my_clash_profile.yaml`)*。

### 第二步：用编辑器修改安全密码与节点参数
1. 找到第 **19** 行的 `secret: "ChangeMeToRandomSecret"`，改成任意高强度随机字符串（防止本机进程/页面无鉴权访问 Clash 控制器）。
2. 找到第 **91** 行开始的 `proxies:` 区域修改节点信息：

```yaml
proxies:
  - name: "⚡ 我的Hysteria2节点"
    type: hysteria2
    server: 1.2.3.4
    port: 57149
    # ports: 20000-50000
    # hop-interval: 30
    password: "YourPasswordHere"
    sni: www.microsoft.com
    skip-cert-verify: false
    fingerprint: "0000000000000000000000000000000000000000000000000000000000000000"
    alpn:
      - h3
    up: "50 Mbps"
    down: "300 Mbps"
```

3. **（重要）按本地真实宽带调整 `up` / `down`**：
   - 建议填写您本地真实宽带的 **80%~90%**（如 300M 宽带填 `up: "50 Mbps"` / `down: "260 Mbps"`；千兆光纤可填 `up: "100 Mbps"` / `down: "900 Mbps"`）。
   - 如果本地只有百兆宽带却盲目填 `1000 Mbps`，会导致路由器/光猫缓冲区膨胀（Bufferbloat）反而变卡。
4. 若填写了固定 IP 服务器，建议在第 **125** 行的 `rules:` 顶部增加一行 `- IP-CIDR,你的服务器IP/32,DIRECT,no-resolve`，确保服务端连接绝不回环。

> ⚠️ **新手避坑**：YAML 对缩进非常严格，不要随意增删行首空格；`proxy-groups` 中的节点名称必须与 `proxies` 下的 `name:` 完全一致。

---

## 三、导入 Clash Verge 客户端

1. 打开 **Clash Verge**。
2. 点击左侧 **【订阅】（Profiles）** -> **【新建】（New）**。
3. 类型选 **`Local`**（本地文件），浏览选择保存好的 `.yaml` 文件并保存。
4. 右键该订阅选择 **【使用 / Select】**，切换到 **【代理】（Proxies）** 确认节点并开启系统代理即可使用。
