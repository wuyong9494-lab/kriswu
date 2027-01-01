# 值班异常通知独立测试服务

这套服务只供获批测试设备试收固定文字的 Apple 远程通知。它与部门平台、排班、Yong、生产网关和 D1 均无连接，默认不启用。不接受真实监控记录或业务字段。需要单独的测试运行环境、可信 HTTPS 入口、测试设备注册和 Apple 推送授权。应用签名必须含相应的 aps-environment 权限。值班内网和日常生产服务无须对外开放。

## 签名检查

2.0 测试分支在分配新构建号时，只读核对主应用的 Apple Bundle ID 和已有推送权限。仅在标识唯一且权限已启用时才给临时分发归档加入 APNs 签名项，并检查最终 IPA。Apple 对 TestFlight 使用名为 `production` 的分发权限。查询不可用或未授权时，保留离线测试，不开通能力，不撤销证书。服务端仍需单独配置和授权。

## 离线验证

在本目录用 Node.js 24.3 或更高版本运行 `node --test test.mjs`。无需安装依赖。测试自动产生一次性签名材料，使用本机随机端口和模拟的 HTTP/2 服务，验证注册、鉴权、重放、过期和请求格式。离线通过仅验证代码，真机收件还要独立核对。

## 批准后的短时测试

在独立临时测试主机以单个进程运行 `node server.mjs`，仅监听 127.0.0.1 的 8076 端口。入口由同机可信 TLS 反向代理提供。代理需保留 Authorization，限制为批准的设备和测试事件来源，禁止记录请求头、请求体、设备标识和 Apple 返回详情。不得把现有公开网关当成转发入口。不要开启 HTTP 调试、密钥转储或进程环境转储。

由受控测试机的密钥管理服务在启动时注入以下变量。勿把变量值写入仓库、命令行、工单或日志。

| 变量 | 用途 |
| --- | --- |
| DUTY_TEST_ENABLE | 仅显式设置 YES 时可启动 |
| DUTY_TEST_APNS_ENV | debug 使用 sandbox，分发测试包使用 testflight |
| DUTY_TEST_APPROVE_TESTFLIGHT | 使用 testflight 时还必须单独明确设置 YES |
| DUTY_TEST_TEAM_ID、DUTY_TEST_KEY_ID | 已批准的 Apple 团队及推送密钥编号 |
| DUTY_TEST_APNS_PEM | 仅允许对应测试的 APNs ES256 私钥，使用多行 PEM 内容，凭证只在服务端 |
| DUTY_TEST_ENROLL_TOKEN | 临时注册凭证，仅发给受邀测试人员 |
| DUTY_TEST_EVENT_TOKEN | 独立测试事件凭证，仅由批准的测试事件发生器使用 |
| DUTY_TEST_UNTIL | 本场测试结束的 Unix 秒时间戳，距启动最多一小时 |

两种 Bearer 凭证独立随机生成，每个用 32 字节随机数转无填充 base64url。每场测试更换。固定 Apple 主题为 com.kriswu.shiftreminder。调试包使用 api.sandbox.push.apple.com。Apple 要求 TestFlight 分发包通过 api.push.apple.com 投递，即使事件来自独立测试服务也一样。两种环境不能混发或自动回退。应使用单独、限定主题和环境的获批 APNs 密钥。不能把 Apple 的分发通道等同于设备隔离。只向批准的测试安装开放注册，严格限制和回收邀请凭证。

## 接口

仅接受下列精确路径。POST 使用 application/json，正文最大 1024 字节。所有操作使用 Authorization 请求头，Bearer 后放对应凭证。禁止携带 Cookie、查询参数、额外业务字段和浏览器跨域请求。

| 方法及路径 | 凭证 | 数据与返回 |
| --- | --- | --- |
| POST /v1/subscriptions | 临时注册凭证 | 正文包含 device 与 kind 两项。device 是 16 至 256 字节 Apple 设备令牌的十六进制表示，kind 固定为 duty.test.alert.v1。200 返回 cancellation 和 expires 两项 |
| DELETE /v1/subscriptions | 本次 cancellation | 无正文。注销凭证为 64 位小写十六进制字符串。重复调用、令牌已轮换或租约已过期均返回 204 |
| POST /v1/events | 独立测试事件凭证 | 仅允许合成 id、revision 与 category。202 且 accepted 为 true 表示已纳入派发队列，false 表示重复或旧版本。不能作为真机送达回执 |

示例事件仅包含合成数据。

```json
{"id":"SAMPLE_001","revision":1,"category":"devices"}
```

id 为 8 至 48 个英文字母、数字、下划线或短横线组成的无业务含义代号。revision 取 1 到 2147483647 的整数。同一代号只允许一个类别，类别变更返回 409。category 允许 telemetry、production、uplinks、returns、devices。不要加入异常名称、设备或人员信息、网络地址、时刻、站点和坐标。各类事件都只发同一条带 TEST 标识的中文通知，设备收到的 payload 仅有 kind、aps.alert.title、aps.alert.body。

服务只在内存中保留当前场次的注册与去重信息，最多 12 个设备、128 个事件标识。每滚动一分钟最多接纳 24 次设备注册和 4 次新通知，超限返回 429。重复注册同一设备会替换注销凭证。设备令牌改变时客户端须先注销旧租约，再注册新的设备令牌。撤销或到期后不会派发排队中的通知，已经送交 Apple 的通知无法撤回。APNs 不缓存离线通知，服务不自动重试。过期与进程退出均会清空本场注册，重新测试需要新的注册。

## 真机验收

1. 在测试入口确认代理条件和令牌权限。先在批准的测试机完成注册，确认手机允许通知。
2. 退到后台并锁屏，由测试事件发生器提交一条合成事件。核对手机只显示通用 TEST 提醒，无业务正文。
3. 用同一 id 和 revision 重发，再递增 revision。核对旧事件被抑制，更新可通知。
4. 注销、令牌过期和离线三种状态分别试验，核对没有积压补发。测试结束后销毁临时凭证、关闭代理路径并停止进程。
