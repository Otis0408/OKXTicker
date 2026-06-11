# OKXTicker

macOS 菜单栏应用，实时显示 OKX 行情（WebSocket 推送）。

## 使用

- 启动：双击 `/Applications/OKXTicker.app`
- 状态栏直接显示各币种实时价格，绿涨红跌（▴/▾ 为 24h 涨跌方向）
- 配置 API 后，状态栏会在「行情」和「账户资产 + 今日收益」之间滚动轮换（新内容从上往下滑入）
- 点击状态栏图标打开下拉菜单：
  - 每个币种一行，显示完整价格和 24 小时涨跌幅，点击可跳转 OKX 交易页
  - 总资产 / 今日收益详情（配置 API 后）
  - 「选择币种」子菜单：勾选/取消勾选即可增删币种，自动记忆
  - 「轮换间隔」子菜单：不轮换 / 3 秒 / 5 秒（默认）/ 10 秒
  - 「配置 OKX API…」/「重新连接」/「退出」
- 断线自动重连（指数退避），每 20 秒心跳保活

## OKX API 配置（账户资产显示）

1. 在 OKX 网页版「个人中心 → API」创建 API Key，权限**只勾选「读取」**，建议绑定本机 IP
2. 菜单 → 「配置 OKX API…」，填入 API Key / Secret / Passphrase
3. 密钥保存在 macOS 钥匙串（不落明文文件）；重新编译 app 后系统可能再次弹钥匙串授权，点「始终允许」即可

资产数据说明：

- 总资产用 `/api/v5/asset/asset-valuation`（资金 + 交易 + 金融账户合计，美元计价），若 API 无资金账户读取权限则退回交易账户权益 `totalEq`，每 30 秒刷新
- **今日收益 = 当前总资产 − 本地 0 点资产基线**。OKX API 不提供资产历史曲线，基线由本机推算：
  - app 跨夜运行时，取 0 点后第一次轮询的值（误差 ≤30 秒）
  - 夜里 Mac 关机/睡眠时，用本机记录的资产快照（每 5 分钟一个，保留 48 小时）在 0 点前后线性插值
  - 当天有充值/提现仍会使该数字失真；与 OKX App 的数字可能有小幅出入（App 端按其服务器快照计算，且有 5-10 分钟延迟）

## 重新编译打包

```sh
./make_app.sh   # 编译 + 打包 + 安装到 /Applications
```

## 高级配置（UserDefaults）

如需更换 WebSocket 地址（如 AWS 节点）：

```sh
defaults write local.otis.okxticker wsURL "wss://wsaws.okx.com:8443/ws/v5/public"
```

如需添加子菜单里没有的交易对，可直接写入后重启：

```sh
defaults write local.otis.okxticker symbols -array BTC-USDT ETH-USDT BTC-USDC
```

## 开机自启

系统设置 → 通用 → 登录项 → 添加 `OKXTicker.app`。
