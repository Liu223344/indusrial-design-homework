# MES 工业软件实训接力说明

本项目实现物料、工单和报工。实训程序在 Windows 上通过了 25 项接口测试，演示视频记录了新建物料、创建工单、两次报工达标完工，以及拦截删除被工单引用的物料。

## 从哪里开始

| 要做的事 | 文件或位置 |
| --- | --- |
| 改程序 | 在仓库的 `src/MesOrders` 修改 C# 和网页，数据库及报工规则在 `database` |
| 在本机运行 | 解压 `01 项目源码.zip`，从里面的 `README.md` 开始，运行 `Start-Submission.ps1` |
| 重跑接口测试 | 启动程序后执行 `Verify-MesOrders.ps1`，把新结果同步到测试表 |
| 改设计或答辩 | 编辑交付材料里的 Word 和 PowerPoint 文件。程序界面或业务流程有改动时，更新对应截图与视频 |
| 核对作业要求 | 阅读 `原始要求` 里的课程提交要求 |

构建需要 Windows、PowerShell 7、.NET SDK、ASP.NET Core 3.1 运行时、SQL Server LocalDB 和 `sqlcmd`。启动脚本还需要课程原始 SMOM 工程里的 `nupkgs` 和兼容 DLL。安装命令如下，路径换成自己机器上的课程工程路径。

```powershell
./Start-Submission.ps1 -CourseKit 'D:/industry_design/SMOM.Exam.V10.1'
```

打开 `http://localhost:8090/mes-orders/index.html` 运行本机演示。保留启动窗口，另开 PowerShell 运行测试。

```powershell
./Verify-MesOrders.ps1 -ResultPath ./mes-test-results.json
```

如果接手人只收到 ZIP，里面的 `项目仓库源码` 也有可编辑代码。修改后，要把更新同步到提交用的源码包和各交付文件。Windows 验收通过后再打总包。

## 提交前还要做的事

- [ ] **1 号** 确认五位组员的姓名、学号、班级、实训地点、时间和指导教师，补到封面与源码 README。
- [ ] **2、3 号** 核对分管模块和设计文档的负责人。若改动功能，在 Windows 上重新构建并复测。
- [ ] **4 号** 收齐五位成员确认的个人总结，检查 PPT 与视频和提交源码一致。实训报告现有小组总结超过 2000 字，五份个人参考稿各超过 500 字。
- [ ] **5 号** 确认测试记录涵盖提交版本。当前结果为 25 项通过，测试表注明了自动执行人。
- [ ] **指定提交人** 用最终文件重打总压缩包，按老师要求在 2026 年 12 月 24 日前由一人上传砺儒云。
