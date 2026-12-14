# Code signing policy

PaneFold is maintained by [liangyuanhere-png](https://github.com/liangyuanhere-png). The owner serves as author, reviewer of external contributions and release approver. Changes from outside contributors require review. Each production signature requires explicit approval of the source commit and build by the maintainer. The signing policy requires multi-factor authentication on GitHub and SignPath.

**Status** — The first [Windows preview](https://github.com/liangyuanhere-png/PaneFold/releases/tag/windows-v1.0.0-preview.1) is unsigned. The following attribution applies only to future builds approved and signed under the [foundation's program](https://signpath.org/terms).

> Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org/).

The [Windows workflow](../../.github/workflows/windows.yml) builds the project on GitHub-hosted runners. Our [artifact policy](SignPath.xml) selects only the app host, application assembly and core library built from this repository. The original third-party files are distributed separately within the ZIP. In particular, Windows Smart App Control may block the upstream Tesseract executable or its libraries even when PaneFold itself is signed. Keep your system protections enabled.

## Privacy

PaneFold works locally. It does not send screenshots, notes, window information or usage data to a server. Region capture runs only on request. Tesseract receives the selected image locally and uses the included language models. Window titles are used for the picker and are not saved to disk. [Local storage and removal instructions](../README.md#本地数据) explain how to remove saved content. Only project binaries and build metadata enter the signing process.

## 维护者配置

1. 通过[基金会申请](https://signpath.org/apply)后，在 GitHub 和 SignPath 上确认多因素认证。由仓库维护者在 SignPath 关联本项目的 GitHub 可信构建来源，限定 `liangyuanhere-png/PaneFold`、`main` 和本仓库的 Windows 工作流。按[官方集成文档](https://docs.signpath.io/trusted-build-systems/github)配置项目权限。如需安装 GitHub App，只授权本仓库。
2. 在 SignPath 创建或更新 Artifact Configuration，导入 [SignPath.xml](SignPath.xml)。输入是 GitHub 生成的 ZIP，根目录只有 `PaneFold.exe`、`PaneFold.dll` 和 `PaneFold.Core.dll`。产品名为 `PaneFold`，必填参数 `version` 取自 [Directory.Build.props](../Directory.Build.props)。更改 XML 后也要同步更新 SignPath 上的配置。
3. 为正式签名策略指定人工批准人，使用只具备提交权限的令牌。在 [Actions Secrets](https://github.com/liangyuanhere-png/PaneFold/settings/secrets/actions) 保存 `SIGNPATH_API_TOKEN`。在 [Actions Variables](https://github.com/liangyuanhere-png/PaneFold/settings/variables/actions) 中填写以下项目配置。不要把令牌放进代码、日志或聊天。

| 仓库变量 | 值 |
| --- | --- |
| `SIGNPATH_ORGANIZATION_ID` | SignPath 组织 ID |
| `SIGNPATH_PROJECT_SLUG` | PaneFold 的项目标识 |
| `SIGNPATH_SIGNING_POLICY_SLUG` | 需人工审批的正式签名策略标识 |
| `SIGNPATH_ARTIFACT_CONFIGURATION_SLUG` | 已导入上述 XML 的配置标识 |

## 构建和发布

- 向 `main` 推送 Windows 相关改动会运行自动测试、界面和识字自检、元数据检查，并测试未签名文件能否被拦下。也可在 [Actions](https://github.com/liangyuanhere-png/PaneFold/actions/workflows/windows.yml) 手动运行，默认只验证。
- 发布前确认版本号尚未使用。版本格式为 `X.Y.Z` 或 `X.Y.Z-preview.N`。在 `main` 手动运行并勾选 `publish`，工作流会在构建成功后请求签名。维护者核对提交号、源代码、工作流和签名文件清单后，在 SignPath 中批准。等待上限为一小时。
- 工作流检查三份文件的产品名、版本、受信任的 Authenticode 签名、发布者和时间戳。只有已列明的三个上游 OCR 组件允许缺少签名。重新组包并通过自检后，工作流为同一提交创建 `windows-v<版本号>` 标签及 GitHub Release，上传免安装 ZIP 和 SHA-256 校验文件。预览版自动标记为预发布。
- 缺少配置、审批被拒、签名异常或自检失败都会停止发布。已有标签不会被覆盖。若上游 OCR 文件仍遭拦截，需要上游提供可信签名的版本。
