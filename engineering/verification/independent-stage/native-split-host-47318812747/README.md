# 指定源码的 Release 构建与验收夹具编译

[GitHub Actions 47318812747](https://github.com/haohongfei2001-png/nearpane/actions/runs/47318812747/job/144992692776) 在独立 runner 1000063114 从 `be4454f8b95bda79964a84f3440c9ddfa4753a26` 构建完整工程 Release。构建与 bundle 签名检查 PASS。验收用外部 SplitViewHelper 编译 FAIL，独立 swiftc 编译单元中无法导入 NearpaneCore。原记录标出 `runtimeToolsBuild`、fixtureProcessesStarted=0、foreignWindowWrites=0，宿主 R4 路径 NOT RUN。原包在同一作业上传，供精确源码的独立宿主复验。

[9 个文件的原始字节](raw-evidence.zip) · [工件及各文件 SHA-256](manifest.json) · [候选包映像](host-identity.json) · [实体 Mac 日用 Host 只读记录](protected-installation.json)
