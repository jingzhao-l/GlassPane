import Foundation
import ApplicationServices
import GlassPaneEngine

/// glasspaned — the P0 engine daemon. Serves the v0 local-socket protocol
/// (P0 spec §3) on a Unix domain socket with 0600 permissions.
///
/// Every mutable location (evidence archive, projects.json, approvals.json,
/// probe socket) is derived from **one** state root: the directory named by
/// `--state-dir <path>`, or — when nothing was named — the per-user folder
/// under this process's home directory, which does **not** follow a `HOME`
/// override. A run that has to stay off the developer's own state names
/// `--state-dir`; every subcommand resolves the same root.
///
/// Usage:
///   glasspaned [--state-dir <path>] [--socket-path <path>] [--verbose|-v]
///   glasspaned --grant-accessibility
///   glasspaned --check-screen-permission
///   glasspaned --guide-screen-permission
///   glasspaned --permissions
///   glasspaned --request-permission <kind>
///   glasspaned [--state-dir <path>] --list-projects
///   glasspaned [--state-dir <path>] --project-prune [--dry-run]
///   glasspaned [--state-dir <path>] --project-remove <id> [--dry-run]
///   glasspaned [--state-dir <path>] --active-project <project-id>
///   glasspaned [--state-dir <path>] --approval-audit | --approval-verify
///   glasspaned [--state-dir <path>] --prune-evidence [--older-than <days>] [--project <id>] [--dry-run]
///   glasspaned [--state-dir <path>] --evidence-stats [--project <id>]
///   glasspaned --recipe-validate <path>
///   glasspaned [--no-probe] [--probe-socket-path <path>] [--no-c33]
///   glasspaned [--state-dir <path>] [--force-socket] [--force-probe-socket]
///   glasspaned --version
///   glasspaned -h
///
/// Every flag the parser accepts, exhaustively (what each one does is what
/// `--help` prints; this line exists because the block above is a synopsis and
/// a synopsis drifts — it used to omit `--version`, `--no-c33`, `--force-socket`,
/// `--recipe-validate` and `--check-input-permission`, which is how a maintainer
/// reading this file ended up with a flag list that was wrong three ways at
/// once. `DaemonVersionFlagTests.testParsedFlagsAndUsageTextListTheSameFlags`
/// now compares this line, the `case` labels of `parseArguments` and
/// `printUsage()` as three sets that have to be equal, short forms included):
///   --active-project, --approval-audit, --approval-verify, --check-accessibility,
///   --check-developer-tools, --check-input-permission, --check-screen-permission,
///   --dry-run, --evidence-stats, --force-probe-socket, --force-socket,
///   --grant-accessibility, --guide-screen-permission, -h, --help, --list-projects,
///   --no-c33, --no-probe, --older-than, --permissions, --probe-socket-path,
///   --project, --project-prune, --project-remove, --prune-evidence,
///   --recipe-validate, --request-permission, --socket-path, --state-dir,
///   --unattended-window, -v, --verbose, --version
///
/// The permission commands above read no state, so they take no state root;
/// every other line resolves exactly one, and `--state-dir` is how it is named.

private struct Options {
    var socketPath: String?
    /// The state root named by `--state-dir`. nil means **nothing was named**,
    /// which is different from naming the home folder: the daemon says so on
    /// stderr when it touches state, because "injected" and "fell back" are the
    /// two outcomes a smoke gate has to tell apart.
    var stateDir: StateRoot?
    var verbose = false
    var grantAccessibility = false
    var checkScreenPermission = false
    var guideScreenPermission = false
    var checkInputPermission = false
    var checkAccessibility = false
    var permissionsJSON = false
    var requestPermission: PermissionKind?
    var forceSocket = false
    var forceProbeSocket = false
    var listProjects = false
    var activeProjectId: String?
    /// P1 §12.3.1：注册表的两条写入命令。面板的"清理测试残留"与"删除这个项目"
    /// 只有这一条出口——它自己不写 `projects.json`，因为运行中的 daemon 内存里
    /// 持有一份表，面板直接覆写会被它下一次写盘静默冲掉。
    var projectPrune = false
    var projectRemoveId: String?
    var recipeValidate: String?
    var approvalAudit = false
    var approvalVerify = false
    var pruneEvidence = false
    /// `--version` — print the same literal `hello` reports, and exit. The updater
    /// pairs this reading with the bundle's `CFBundleShortVersionString`
    /// (`updater/lib/version.js`); until 1.10.0 the daemon never answered it, so
    /// that pairing had exactly one live leg and the tests were covering the other
    /// one with a shell stub that printed a version for *any* argument.
    var printVersion = false
    var pruneOlderThanDays = 30
    var maintenanceProjectId: String?
    var pruneDryRun = false
    var evidenceStats = false
    var c33Enabled = true
    /// R3-1: `--unattended-window` — the operator states that no human input
    /// reaches this machine while the daemon works. A declaration, never a
    /// measurement, and it cannot override one (see `EngineCore`).
    var unattendedWindowDeclared = false
    var checkDeveloperTools = false
    var probeSocketPath: String?
    var probeEnabled = true
    /// **出现过**的修饰旗标名单（不是它们的值）：`--dry-run` 与"给了 `--dry-run`"在
    /// `Options` 里是同一个 `true`，可"这条命令根本不读它"这件事只有数过 argv 才说得出。
    /// 分发段因此读这一份名单，而不是猜哪个布尔被设过（默认值 30 的 `--older-than`
    /// 用值本身永远数不出来）。
    var appearedModifiers: Set<String> = []
}

private enum ParseResult {
    case parsed(Options)
    case help
    case error(String)
    case errorCode(String, Int32)
}

private func parseArguments(_ rawArguments: [String]) -> ParseResult {
    // `--key=value` is one spelling of one thing, so it gets one handling: expand it
    // here and every value-taking flag accepts both forms through its own case label.
    // Two flags used to carry hand-written `=` branches (`--state-dir=`, `--socket-path=`)
    // while `--older-than=7`, `--request-permission=accessibility` and the rest fell
    // through to "unknown argument" with exit 64 — an agent reading one grammar for the
    // CLI had to memorise which two flags were special.
    var arguments: [String] = []
    arguments.reserveCapacity(rawArguments.count)
    for argument in rawArguments {
        guard argument.hasPrefix("--"), let cut = argument.firstIndex(of: "=") else {
            arguments.append(argument)
            continue
        }
        arguments.append(String(argument[..<cut]))
        arguments.append(String(argument[argument.index(after: cut)...]))
    }
    var options = Options()
    // 每一枚取值旗在这一串 argv 里见过没有（S4-1）。判据本体在
    // `ValueFlagLedger`（`--state-dir A --state-dir B` 从前 rc 0、A 被静默丢弃、stderr 零
    // 字节——"后来者胜"从来没被谁写下过，它只是第二次赋值的结果）。这里只负责**在每个
    // 取值点问一次**：值先要能用，然后再问这一串里是不是给了两次。
    var valueFlags = ValueFlagLedger()
    var index = 1
    while index < arguments.count {
        let argument = arguments[index]
        if OneShotFlagScope.modifiers.contains(argument) {
            options.appearedModifiers.insert(argument)
        }
        switch argument {
        case "--help", "-h":
            return .help
        case "--version":
            options.printVersion = true
        case "--verbose", "-v":
            options.verbose = true
        case "--grant-accessibility":
            options.grantAccessibility = true
        case "--check-screen-permission":
            options.checkScreenPermission = true
        case "--guide-screen-permission":
            options.guideScreenPermission = true
        case "--check-input-permission":
            options.checkInputPermission = true
        case "--check-accessibility":
            options.checkAccessibility = true
        case "--permissions":
            options.permissionsJSON = true
        case "--request-permission":
            // Both of these are usage errors in the same sense as `--state-dir` with
            // nothing after it, so they take the `.error` route: message **plus the
            // whole usage block**, exit 64. They used to be `.errorCode(…, 64)`,
            // which writes one stderr line and no usage — while `--help`'s 64 entry
            // promises the block ("printed with the whole usage block") and the five
            // sibling value flags (`--state-dir`, `--socket-path`,
            // `--probe-socket-path`, `--active-project`, `--project`,
            // `--recipe-validate`) all print it. Measured on this machine at HEAD:
            // rc=64, one stderr line, 0 bytes of stdout. Same failure class, two
            // different answers — and the quieter one taught a caller nothing.
            let permissionValue = ArgumentValue.follow(arguments, after: index)
            if let refusal = ArgumentValue.usageError(
                flag: "--request-permission",
                expects: "one of: accessibility | input-monitoring | screen-recording | developer-tools",
                value: permissionValue
            ) {
                return .error(refusal)
            }
            guard case .value(let cliValue) = permissionValue else {
                // `usageError` 已经拦下另外两支，这里只是把"有值"这一个形状交给编译器。
                return .error("--request-permission requires a value")
            }
            index += 1
            guard let kind = PermissionKind.from(cliValue: cliValue) else {
                return .error("--request-permission unknown kind: \(cliValue)")
            }
            if let refusal = valueFlags.note(flag: "--request-permission", value: cliValue) {
                return .error(refusal)
            }
            options.requestPermission = kind
        case "--check-developer-tools":
            options.checkDeveloperTools = true
        case "--no-c33":
            options.c33Enabled = false
        case "--unattended-window":
            // No value: it states one thing about this process's environment and
            // takes no argument to take it wrong.
            options.unattendedWindowDeclared = true
        case "--no-probe":
            options.probeEnabled = false
        case "--probe-socket-path":
            // X-22's rule, now also for the named sockets, and from the same
            // function: `--socket-path` / `--probe-socket-path` are refused by
            // `StateRootArgument.rejection`, the one rule set `--state-dir`
            // uses, so the three flags cannot disagree about what counts as a
            // path. Decided here, at the parse, because a relative value is not
            // harmless: the listener chmods its own parent directory to 0700, so
            // `--socket-path ./s.sock` from ~/Documents tightens ~/Documents and
            // keeps it tightened even when the bind later fails and this run
            // exits.
            let probeSocketRaw = index + 1 < arguments.count ? arguments[index + 1] : nil
            if let reason = StateRootArgument.rejection(for: probeSocketRaw) {
                return .error("--probe-socket-path \(reason)")
            }
            // S4-3：同一危害的第二个入口。探针监听者和 engine 监听者共用 `SocketDirectoryRule`，
            // 而那条规则 chmod 的是 socket 的**父目录**——`--state-dir ~` 早就被同一条判据拒了，
            // `--probe-socket-path "$HOME/probe.sock"` 却没有，于是它把家目录收成 0700 并把引擎
            // 文件放在用户的东西旁边。判据仍住在 `StateRootArgument` 里，这里换的只是测量对象
            // （父目录），因为两处危害是同一件：动别人不该动的目录。
            if let raw = probeSocketRaw, let reason = StateRootArgument.rejectionForSocketParent(of: raw) {
                return .error("--probe-socket-path \(reason)")
            }
            index += 1
            if let refusal = valueFlags.note(flag: "--probe-socket-path", value: arguments[index]) {
                return .error(refusal)
            }
            options.probeSocketPath = arguments[index]
        case "--force-socket":
            options.forceSocket = true
        case "--force-probe-socket":
            options.forceProbeSocket = true
        case "--state-dir":
            // The value is consumed only when it is a value: refusal follows
            // `--probe-socket-path` (a token that is another flag is not a
            // path) and additionally demands an absolute path, because a
            // relative one would make the state root depend on the working
            // directory this process was started in. `.error` is the usage
            // route: message to stderr, usage printed, exit 64.
            switch StateRootArgument(raw: index + 1 < arguments.count ? arguments[index + 1] : nil) {
            case .named(let root):
                index += 1
                // S4-1：值能用不代表这串 argv 成立。`--state-dir A --state-dir B` 从前把 A
                // 丢了、一个字不说地按 B 跑出去（实测 rc 0 + stderr 零字节），而本文件开头写的
                // 是"一次运行只解析一个根"。
                if let refusal = valueFlags.note(flag: "--state-dir", value: arguments[index]) {
                    return .error(refusal)
                }
                options.stateDir = root
            case .rejected(let reason):
                return .error("--state-dir \(reason)")
            }
        case "--list-projects":
            options.listProjects = true
        case "--active-project":
            // 六个取值旗共用 `ArgumentValue` 那一条判据：后面那面旗不是值，也不许被吃掉。
            let projectIdValue = ArgumentValue.follow(arguments, after: index)
            if let refusal = ArgumentValue.usageError(
                flag: "--active-project", expects: "a project ID", value: projectIdValue
            ) {
                return .error(refusal)
            }
            guard case .value(let projectId) = projectIdValue else { return .error("--active-project requires a project ID") }
            index += 1
            if let refusal = valueFlags.note(flag: "--active-project", value: projectId) {
                return .error(refusal)
            }
            options.activeProjectId = projectId
        case "--project-prune":
            options.projectPrune = true
        case "--project-remove":
            let removeValue = ArgumentValue.follow(arguments, after: index)
            if let refusal = ArgumentValue.usageError(
                flag: "--project-remove", expects: "a project ID", value: removeValue
            ) {
                // 与 `--active-project` 缺值同一码、同一形状（都是 64 + 整块 usage）。
                // 从前这两支一个回 2 一个回 64，同一个失败类两套退出码，读 rc 的人
                // 无法预判（`--help` 虽然如实写了两个码，但"照表分叉"的调用方仍是猜）。
                return .error(refusal)
            }
            guard case .value(let removeId) = removeValue else { return .error("--project-remove requires a project ID") }
            index += 1
            // S4-1：`--project-remove idA --project-remove idB` 从前只处理 idB（rc 3，idA 一个字
            // 没提）。删注册项是一次写盘动作，"哪一个 id 被删了"不许由赋值顺序决定。
            if let refusal = valueFlags.note(flag: "--project-remove", value: removeId) {
                return .error(refusal)
            }
            options.projectRemoveId = removeId
        case "--recipe-validate":
            let recipeValue = ArgumentValue.follow(arguments, after: index)
            if let refusal = ArgumentValue.usageError(
                flag: "--recipe-validate", expects: "a file path", value: recipeValue
            ) {
                return .error(refusal)
            }
            guard case .value(let recipePath) = recipeValue else { return .error("--recipe-validate requires a file path") }
            index += 1
            if let refusal = valueFlags.note(flag: "--recipe-validate", value: recipePath) {
                return .error(refusal)
            }
            options.recipeValidate = recipePath
        case "--approval-audit":
            options.approvalAudit = true
        case "--approval-verify":
            options.approvalVerify = true
        case "--prune-evidence":
            options.pruneEvidence = true
        case "--evidence-stats":
            options.evidenceStats = true
        case "--older-than":
            let daysValue = ArgumentValue.follow(arguments, after: index)
            if let refusal = ArgumentValue.usageError(
                flag: "--older-than", expects: "a day count", value: daysValue
            ) {
                // 缺值 = 用法错（64 + 整块 usage，与其余取值开关同一条）。
                return .error(refusal)
            }
            guard case .value(let daysToken) = daysValue else {
                return .error("--older-than requires a day count")
            }
            index += 1
            guard let days = Int(daysToken), days >= 1 else {
                // 值给到了却用不了 = 2：旗标听懂了，它带的这个值没听懂（`--help` 的
                // 2 段说的就是这一档）。
                return .errorCode("--older-than requires a positive integer (days), got: \(daysToken)", 2)
            }
            if let refusal = valueFlags.note(flag: "--older-than", value: daysToken) {
                return .error(refusal)
            }
            options.pruneOlderThanDays = days
        case "--project":
            let projectValue = ArgumentValue.follow(arguments, after: index)
            if let refusal = ArgumentValue.usageError(
                flag: "--project", expects: "a project ID", value: projectValue
            ) {
                return .error(refusal)
            }
            guard case .value(let projectId) = projectValue else { return .error("--project requires a project ID") }
            index += 1
            if let refusal = valueFlags.note(flag: "--project", value: projectId) {
                return .error(refusal)
            }
            options.maintenanceProjectId = projectId
        case "--dry-run":
            options.pruneDryRun = true
        case "--socket-path":
            // Absolute-path rule at the parse (X-22 sibling, above) — nothing
            // above this line may touch a directory, and this one is reached
            // before `prepareSocketDirectory` could chmod it.
            // `StateRootArgument.classify` already refuses (a) a token that is
            // another flag and (b) a relative path, which is exactly the pair this
            // run needed: `--socket-path --force-socket` used to eat the takeover
            // flag and bind a socket named `--force-socket` in the CWD, and a bare
            // file name skipped the 0700-parent enforcement entirely because
            // `deletingLastPathComponent` was empty. Both go through the shared
            // validator now, so the two spellings cannot disagree.
            let socketRaw = index + 1 < arguments.count ? arguments[index + 1] : nil
            if let reason = StateRootArgument.rejection(for: socketRaw) {
                return .error("--socket-path \(reason)")
            }
            // S4-3 的第二个入口，与上面 `--probe-socket-path` 同一判据、同一次测量对象：
            // `prepareSocketDirectory()` 拿 `deletingLastPathComponent` 去 `chmod(0700)`，
            // 所以 `--socket-path "$HOME/engine.sock"` 动的就是家目录本身——而这件事从前只在
            // `--state-dir` 上有闸。`SocketDirectoryRule.enforce` 现在也自己兜底，但那条是
            // 兜底，命令行要在**一个目录都没动之前**就把话说清楚。
            if let raw = socketRaw, let reason = StateRootArgument.rejectionForSocketParent(of: raw) {
                return .error("--socket-path \(reason)")
            }
            index += 1
            if let refusal = valueFlags.note(flag: "--socket-path", value: arguments[index]) {
                return .error(refusal)
            }
            options.socketPath = arguments[index]
        default:
            // Every `--key=value` spelling was already split at the top of this
            // function, so an argument reaching here is one this parser does not know.
            return .error("unknown argument: \(argument)")
        }
        index += 1
    }
    return .parsed(options)
}

// MARK: - Which modifier flags this invocation actually honours

/// 一次运行（**两种形态都算**）里，一枚修饰旗标**归不归这一趟读**的表。
///
/// 为什么需要这张表：`--state-dir X --list-projects --older-than 7` 这类调用（HEAD 上实测
/// rc=0、一个字不提示）把两副形态混在了一条 argv 里——分发段是那条 first-match 的 `if` 链，
/// 命中一次性命令就 `exit`，服务形态那批旗标从此没有任何读者。socket 面早就有对照：
/// `Dispatcher.acceptedParamKeys` + `requireOnlyKnownKeys` 把 params 里读不到的键判成缺陷，
/// CLI 面却留着"一表达过意图的旗标被静默吃掉"。这里把 CLI 面补齐，判据与那条链同源：
/// 只列分发段**真的读**的那几枚。
///
/// 2026-10-29 S4-2 补的是**另一侧**：同一枚 `--older-than` 配 `--list-projects` 是 64 + 整块
/// usage，而 `--state-dir X --older-than 7 --dry-run`（不给任何一次性命令）却真的把 daemon 起
/// 来、打了 `listening on`、SIGTERM 后 rc 0、stderr 零字节——三条问的都是"按年龄删多久以前的
/// 证据"，没有任何代码读它们。范围检查从前写在 `if let oneShotCommand` 里面，所以只有"命名了
/// 一条命令"的运行才有资格被检查。现在两种形态共用同一条链：命令形态问
/// `allowedModifiers(for:)`，服务形态问 `serviceFormModifiers`。
private enum OneShotFlagScope {
    /// 会改变一次运行行为的修饰旗标全集（服务形态的那批 + 维护命令的取值旗标）。
    /// `--state-dir` 与 `-v/--verbose` 不在这里：见 `stateNotice` 与 `verboseNotice`。
    static let modifiers: Set<String> = [
        "--dry-run", "--older-than", "--project",
        "--socket-path", "--probe-socket-path", "--force-socket", "--force-probe-socket",
        "--no-probe", "--no-c33", "--unattended-window",
    ]

    /// 这一趟不起任何一次性命令、而是把 socket 服务起来时，真的被读的修饰旗标（判据同
    /// `allowedModifiers`：只列分发段之后那些代码真的碰到的键——`options.socketPath`、
    /// `options.probeSocketPath`、`options.forceSocket`、`options.forceProbeSocket`、
    /// `options.probeEnabled`、`options.c33Enabled`、`options.unattendedWindowDeclared`）。
    /// 不在这一列里的（`--dry-run`、`--older-than`、`--project`）只有**某条**一次性命令才读，
    /// 所以这一趟没跑那条命令时它们一个字都不会生效。
    static let serviceFormModifiers: Set<String> = [
        "--socket-path", "--probe-socket-path", "--force-socket", "--force-probe-socket",
        "--no-probe", "--no-c33", "--unattended-window",
    ]

    /// 每条一次性命令真的读的修饰旗标（判据就是分发段那几行代码：它只碰列出来的键）。
    static func allowedModifiers(for command: String) -> Set<String> {
        switch command {
        case "--project-prune", "--project-remove":
            return ["--dry-run"]
        case "--prune-evidence":
            return ["--dry-run", "--older-than", "--project"]
        case "--evidence-stats":
            return ["--project"]
        default:
            return []
        }
    }

    /// 一条命令都不读状态的那几位（文件头说的就是它们）：`--state-dir` 点名了也不会被
    /// 读到，但**不拒**——点名状态根是唯一一个永远不该被惩罚的动作（拒它会把调用方
    /// 推向"干脆不带隔离根"，那正是本文件 `resolvedStateRoot` 那段注释反对的事）。
    /// 这一趟给一行 stderr 说明它没被读到。
    static let stateFreeCommands: Set<String> = [
        "--version", "--grant-accessibility", "--check-screen-permission",
        "--guide-screen-permission", "--check-input-permission", "--check-accessibility",
        "--permissions", "--request-permission", "--check-developer-tools",
        "--recipe-validate",
    ]

    /// 这一趟该拒绝的旗标：出现过、归全集管、却不为这一趟所读的（命令形态或服务形态）。
    /// 范围按**这一趟的形态**算，不按旗标算——同一枚 `--older-than` 在 `--prune-evidence`
    /// 上是合法参数，在 `--list-projects` 旁边与单独起服务时都是这一串 argv 不成立。
    static func refused(options: Options, allowed: Set<String>) -> [String] {
        options.appearedModifiers
            .intersection(modifiers)
            .subtracting(allowed)
            .sorted()
    }
}

private func printUsage() {
    let usage = """
    glasspaned — GlassPane P0 engine daemon

    USAGE:
        glasspaned [--state-dir <path>] [--socket-path <path>] [--verbose|-v]
        glasspaned --grant-accessibility
        glasspaned --check-screen-permission
        glasspaned --guide-screen-permission
        glasspaned --check-input-permission
        glasspaned --check-accessibility
        glasspaned --check-developer-tools
        glasspaned --permissions
        glasspaned --version
        glasspaned --request-permission <kind>
        glasspaned [--state-dir <path>] --list-projects
        glasspaned [--state-dir <path>] --project-prune [--dry-run]
        glasspaned [--state-dir <path>] --project-remove <project-id> [--dry-run]
        glasspaned [--state-dir <path>] --active-project <project-id>
        glasspaned --recipe-validate <path>
        glasspaned [--state-dir <path>] --approval-audit
        glasspaned [--state-dir <path>] --approval-verify
        glasspaned [--state-dir <path>] --prune-evidence [--older-than <days>] [--project <id>] [--dry-run]
        glasspaned [--state-dir <path>] --evidence-stats [--project <id>]

    OPTIONS:
        --state-dir <path>    The directory this process keeps its state in:
                                 <path>/evidence/ (evidence archive),
                                 <path>/projects.json (project registry),
                                 <path>/approvals.json (approval ledger),
                                 <path>/probe.sock (unless --probe-socket-path
                                 is given) and <path>/daemon.sock (unless
                                 --socket-path is given). Applies to every
                                 subcommand that reads state, always the same
                                 one within a run. Must be an absolute path;
                                 anything else is a usage error (exit 64).
                                 When it is absent the root is the per-user
                                 folder under this process's home directory,
                                 which does **not** follow a HOME environment
                                 variable set by the caller — overriding HOME
                                 does not isolate a run, and a run that needs
                                 isolation has to name --state-dir. The first
                                 state-touching command of such a run writes one
                                 line to stderr saying the home default was used.
                                 Every subcommand accepts it, including the ones that
                                 read no state (`--version`, `--permissions`,
                                 `--request-permission`, `--grant-accessibility`,
                                 `--guide-screen-permission`,
                                 `--check-screen-permission`,
                                 `--check-input-permission`,
                                 `--check-accessibility`,
                                 `--check-developer-tools`, `--recipe-validate`):
                                 naming a root is never punished, but such a run says
                                 on stderr that it did not consult it, rather than
                                 letting the flag vanish without a word.
        --socket-path <path>   Unix socket path (default: ~/.glasspane/engine.sock,
                                 or <state-dir>/daemon.sock when --state-dir names
                                 a root). Must be an **absolute** path: this run
                                 chmods the socket's parent directory to 0700, so
                                 a relative value would tighten whichever
                                 directory the daemon happened to be started in
                                 and keep it tightened even after a failed bind.
                                 Anything else is a usage error (exit 64), decided
                                 before a single directory is touched. The name
                                 must also be free or already a socket: a regular
                                 file, a directory or a symlink here is a fatal
                                 refusal and is never removed.
        --verbose, -v         Log frames and state transitions to stderr — the
                                 serving daemon has the only reader. A one-shot
                                 subcommand prints no log lines, so such a run says
                                 out loud that this flag changed nothing in it.
        --grant-accessibility  Onboarding: ask for accessibility permission **for the
                                 process running this command** — not for the daemon,
                                 whose seat GP_E_AX_UNAVAILABLE is about. It blocks up
                                 to 300s waiting for a person, so it is not an
                                 agent-runnable fix; for the daemon's own seat use
                                 --request-permission accessibility.
        --check-screen-permission   Print screen recording permission state
                                 (granted | unverifiable) and exit — the API behind
                                 this seat answers only "is it on", so a seat that is
                                 switched off, one that was never asked and one refused
                                 in an earlier run all print the same word; nothing here
                                 may claim what the system decided. Unlike
                                 --permissions, exit 0 only means this run took the
                                 measurement; the verdict is the printed word, never
                                 the code
        --guide-screen-permission   Prompt for screen recording permission
                                 (no-op when already granted) and exit; exit 0 only
                                 when the seat reads granted afterwards, 1 for every
                                 other reading — the same rule --request-permission
                                 follows, because a script that branches on the code
                                 must not read a failed onboarding as a grant.
        --check-input-permission    Print input monitoring permission state
                                 (granted | unverifiable) and exit — unverifiable means
                                 this run measured no grant. One boolean cannot say which
                                 of "never asked", "asked and still waiting", "asked and
                                 refused" or "refused in an earlier run" it is, so the
                                 printed word is no verdict about that history. Exit 0
                                 only means the measurement ran; the verdict is the
                                 printed word, not the code
        --check-accessibility      Print this process's accessibility seat
                                 (granted | unverifiable — AX answers one boolean, so a
                                 seat never asked about and a seat switched off cannot be
                                 told apart, and the honest word for that pair is the
                                 second one here) and exit. Exit 0 only means this run
                                 took the measurement; the verdict is the printed word,
                                 not the code
        --version                  Print `glasspaned <version>` and exit 0 — the same literal the
                                 `hello` frame reports, which is the reading
                                 `updater/lib/version.js` pairs with the bundle plist. Reads no state,
                                 so it takes no state root.
        --permissions              Print this process's TCC seats as JSON:
                                 {"subject":…,"permissions":…,"verdict":…,"verdictSeats":…,
                                 "verdictExcludes":…,"seatsNotGranted":…,"next":…} and exit.
                                 The seat keys are spelled the way `--request-permission`
                                 takes them (`accessibility`, `input-monitoring`,
                                 `screen-recording`, `developer-tools`), so a reader can
                                 copy a key straight into the command that asks for that
                                 seat. Called as a
                                 one-shot it measures the one-shot — not whichever
                                 daemon happens to be serving; the `subject` block is
                                 there so a reader can see whose seats these are
                                 (`ProtocolErrors` refuses to let a caller read this
                                 as the daemon's state). Every seat that does not read
                                 `granted` carries a ready command under
                                 `seatsNotGranted`: the `launchctl submit` ask as the
                                 daemon's own identity, plus the Settings pane URL and
                                 the re-read line. The exit code states what the seats
                                 **read**, the same rule `--check-developer-tools`
                                 follows — 0 only when the three seats this command can
                                 measure all read `granted`, 1 for every other reading.
                                 `developer-tools` is **excluded from that verdict**: TCC
                                 answers no query for it, so this command never measures
                                 it and never calls it denied; its entry names
                                 `--check-developer-tools` as the measurement that does.
        --request-permission <kind>  Ask for <kind> TCC access **as this very
                                 process** (no pane navigation, no waiting) and
                                 print the resulting JSON. Kinds: accessibility |
                                 input-monitoring | screen-recording | developer-tools.
                                 The Settings panel invokes this through
                                 `launchctl submit` so the grant lands on the
                                 daemon's own identity instead of its launcher's.
                                 The exit code states what the seat **reads**, not
                                 that the ask ran: 0 only for `granted`, nonzero
                                 (1) for every other reading — the seats this build's
                                 probes can light answer `unverifiable` when the
                                 preflight says nothing more, so an asked-but-unanswered
                                 seat is 1 too, never a grant (a `notDetermined` from an
                                 older daemon's report is 1 as well).
                                 The JSON is printed either way: the report is the
                                 answer, the exit code is the verdict on it.
        --check-developer-tools     Probe debugger capability (launch/attach
                                 three-state JSON); exit 0 only when the **attach**
                                 arm measured ok — the seat this flag answers for is
                                 "can a debugger attach to a process", so a launch-only
                                 success is reported as a measurement of the launch arm
                                 and no grant. Exit 1 for a refusal; exit 5 for an arm
                                 that never reached a verdict (the toolchain is missing
                                 or the probe timed out) — an unmeasured run is not a
                                 refusal, so it does not share exit code 1. The
                                 `verdict` field says which arm said what.
                                 The only human step is the System Settings
                                 checkbox; verification is machine-owned.
        --no-c33             Disable C33 input monitoring (degrade to pure
                                 operation-right mutex; act never blocks on user input)
        --unattended-window  Declare that no human input reaches this machine
                                 while the daemon works (a maintenance harness on a
                                 machine nobody is typing at). It changes the
                                 contamination verdict **only** for a window that no
                                 input monitor watched, and never overrides an input
                                 the monitor actually saw; the archive records the
                                 verdict as a declaration, so a reader can still tell
                                 "somebody watched and saw nothing" from "nobody was
                                 watching and somebody said it was fine". Without it a
                                 --no-c33 daemon cannot produce a `strong` attribution
                                 at all: every window reads as unwatched, so every
                                 window reads contaminated.
        --no-probe           Disable the P6 probe socket (Z5 black-box only;
                                 handlerProbe/stateDiff signals stay null)
        --probe-socket-path <path>  Probe listener path (default: <state-dir>/probe.sock,
                                 which is ~/.glasspane/probe.sock when no root is
                                 named). Same rules as --socket-path: an
                                 **absolute** path or a usage error (exit 64), and
                                 the directory holding it is brought to 0700 and
                                 must belong to this account — a probe name inside
                                 a directory another account can write is one
                                 `unlink` away from being rebound by that account,
                                 which is why binding there is refused rather than
                                 degraded silently.
        --force-socket       Take over the engine socket even when a live daemon
                                 is already serving it (default: refuse and exit 65)
        --force-probe-socket Take over probe.sock even when another listener owns
                                 it (default: start without a probe listener and
                                 keep the Z5 black-box form; the probe listener
                                 never answers hello, so "a connection can be
                                 established" is how its owner is detected)
        --list-projects        List all registered projects (JSON) and exit
        --project-prune [--dry-run]
                               Remove the registry entries that are engine test
                                 residue (P1 §12.3: sample bundle id AND evidence
                                 under a system temp root, both required). With
                                 --dry-run nothing is written and the hit list is
                                 printed. `pruned` counts entries verified gone
                                 from disk, not entries matched; partial failure
                                 exits 1.
        --project-remove <id> [--dry-run]
                               Remove exactly one registration. Unknown id exits 3;
                                 a registry that cannot be read back is refused
                                 (exit 1) rather than overwritten.
        --active-project <id>  Report whether <id> is a registered project (JSON)
                                 and exit. **This command changes nothing**: the
                                 registry stores no active-project field, so the
                                 payload says stateChanged=false. Routing is done by
                                 the attach method — `attach`/`gp_attach` accept a
                                 projectId and that call is what makes a project
                                 active for the rest of the attachment.
        --recipe-validate <path>  Validate a recipe **JSON** file against the frozen
                                 kernel recipe contract (schemaVersion
                                 "glasspane.recipe/0.1-draft", steps {kind, params})
                                 and exit; nothing is written either way
        --approval-audit        Dump the approval ledger (JSON array) and exit
        --approval-verify       Verify the approval hash chain and exit
        --prune-evidence        Prune expired evidence entries and exit
        --older-than <days>     Expiry threshold in days (default: 30; --prune-evidence only)
        --project <id>          Scope maintenance to a project's evidence directory
                                 (a directory the daemon would refuse to archive
                                 into is refused here too: exit 1, stateChanged=false)
        --dry-run               Report what pruning would remove without deleting
        --evidence-stats        Print evidence archive stats (JSON) and exit
        --help, -h            Show this help

    EXIT CODES (the whole set this binary can return; `DaemonExitCodeTests`
    reads them out of this file's own `exit(...)`/`.errorCode(..., N)` sites and
    refuses to let one go undocumented — a caller that has to branch on the
    answer cannot read a usage block that names four of the six):
        0   success, including a read-only answer that reports nothing found —
                and never for a run that printed nothing: a report that cannot be
                encoded answers 1 with an `encodeFailed` refusal on stderr, because
                "zero output plus exit code 0" is the one shape this CLI must never
                return (see `--list-projects`, `--recipe-validate`, `--approval-audit`)
        1   the operation was refused or only partly succeeded (a registry that
                cannot be read back, a project path the store would refuse to
                archive into, partial removal in --project-prune, a
                --request-permission seat that does not read granted, a report
                that could not be encoded for output)
        2   a value-taking flag was given a value this command cannot use:
                --older-than not a positive integer, or --recipe-validate named a file
                that cannot be read. NOT a usage error in the 64 sense: the flag was
                understood, its argument was not
        5   --check-developer-tools could not run its probe: the debugger never answered
                (the toolchain is missing, or the launch/attach arm timed out). This is
                neither granted nor denied — the payload's `verdict` says which arm said
                what, and its `next` names the toolchain step. A run that could not
                measure no longer shares exit code 1 with a refusal.
        3   a named id that is not registered — the one answer for "this mac has no
                such project", whichever command was asked: --project-remove,
                --active-project, and --prune-evidence/--evidence-stats given
                --project <id>. It does NOT mean "the registry could not be read"
                (that is 1, with loadFailed on stderr) nor "the write only partly
                landed" (also 1). One fact, one code: these three branches used to
                answer 1/3/1 for the same input.
        64  usage error, printed with the whole usage block: an unknown argument;
                more than one subcommand in one invocation (this binary answers
                exactly one per invocation, and such a run executes none of them); a
                modifier flag that the named subcommand does not read appearing
                alongside it (`--list-projects --older-than 7` asks for a day count
                nothing can use — the flag is named on stderr and the run executes
                nothing, because the argv itself is malformed); the same, when **no**
                subcommand was named at all — a run that only serves the socket reads
                none of --older-than, --project and --dry-run, so naming one of them
                asks for a maintenance pass nothing will run (`--state-dir X --older-than
                7` used to start the daemon, print its socket line and exit 0, while the
                identical flag beside --list-projects was a usage error); a value-taking
                flag given **twice** in one invocation — one run resolves exactly one
                value per flag, and the last spelling used to win in silence, so both
                values are named on stderr (--state-dir, --socket-path,
                --probe-socket-path, --older-than, --project, --project-remove,
                --active-project, --recipe-validate, --request-permission; a repeated
                flag whose two values agree is refused for the same reason: which one
                won is still not something this run can say); a missing value for
                any value-taking flag — --state-dir, --socket-path,
                --probe-socket-path, --active-project, --project, --project-remove,
                --older-than, --recipe-validate, --request-permission (a missing or
                malformed kind included); an unknown `--request-permission` kind;
                --socket-path or --probe-socket-path naming a socket whose **parent
                directory** is the home directory or `/` — a listener brings the
                directory holding its socket to 0700 before binding, which is the same
                harm `--state-dir ~` was already refused for, so the two entry points
                now share one rule and refuse before touching any directory
        65   a live instance already owns the socket (refuse to displace it)

    PROTOCOL:
        Newline-delimited JSON over the socket; see specs/GlassPane_P0_实施规格_v1.0.md §3.

    """
    FileHandle.standardOutput.write(Data(usage.utf8))
}

// MARK: - State root (X-22)

/// The one state root this process reads and writes through, resolving
/// `--state-dir` against the home default.
///
/// Every state-touching subcommand calls this instead of composing a path of
/// its own: one run, one root, so `--list-projects` cannot read a registry the
/// daemon it reports on is not writing.
///
/// When nothing was named it also writes the line that makes the fallback
/// observable. The other half of the proof is the path each subcommand echoes
/// in its own JSON (`dir`, `registryPath`, `ledgerPath`, `stateRoot`); a run that
/// only points `HOME` at a sandbox is **not** isolated, because the home lookup
/// behind this default never consults that variable, so the line says which root
/// it fell back to instead of letting the fallback read as a choice.
///
/// The daemon calls this *after* the single-instance guard, because a second
/// instance that exits 65 must not announce a root it then never touches — and
/// must not tighten one either.
private func resolvedStateRoot(injected: StateRoot?) -> StateRoot {
    if let injected { return injected }
    let root = StateRoot.homeDefault()
    let notice = "glasspaned: --state-dir was not given — state is read and written "
        + "under the home default \(root.path). That default does not consult a HOME "
        + "environment variable, so pointing HOME at a sandbox does not isolate this "
        + "run; pass --state-dir <path> to name the root."
    FileHandle.standardError.write(Data((notice + "\n").utf8))
    return root
}

// MARK: - Permission subject surface (P1 spec v1.2 §11.2)

/// 本进程的权限探针集合：daemon 是四类 TCC 席位的**唯一合法主体**，因此
/// 席位由这里求值，并随 `hello` 自报给设置面板（面板不得代测）。
private let permissionProbes = PermissionProbeSet()

/// 权限快照的对外 JSON 形态（CLI `--permissions` / `--request-permission` 共用）。
///
/// 席位出键用 `PermissionKind.cliValue`（`input-monitoring`、`screen-recording`、
/// `developer-tools`），与 `--request-permission` **吃**的名字同一个真源：从前这一面出
/// camelCase、那条命令吃 kebab-case，读到一个键名再照着喂回另一条命令就是一次失败的
/// 调用。`hello` 线上那一面仍是 camelCase（协议形状，本轮不动，见
/// `DaemonPermissionSnapshot.permissionsWire`），而读侧两种拼写都认。
private func permissionSnapshotJSON(_ snapshot: DaemonPermissionSnapshot) -> [String: Any] {
    let subject = snapshot.subject.wireValue.merging(
        ["entryName": snapshot.subject.tccEntryName],
        uniquingKeysWith: { _, new in new }
    )
    return ["subject": subject, "permissions": PermissionSeatReport.cliWire(statuses: snapshot.statuses)]
}

/// CLI 的机器可读出口：任何一行都经过 JSON 转义（R5-03）。历史上这几处是字符串
/// 插值拼 JSON / 直接原文打印，把 agent 自撰的 `displayName` 与路径原样送上终端
/// （OSC-52 复制序列、ANSI 光标移动都可执行）。转义口径与 `--list-projects` 的
/// JSONEncoder 一致：<0x20 控制字符、引号、反斜杠一律转义，斜杠不转义。
///
/// 这里同时是**全部**机器可读出口唯一的收口点，所以"编不出去"这一支也归它管。
/// 从前它写的是 `guard let line = AgentText.jsonLine(object) else { return }`：
/// 编不出去的那一次一个字都不写，控制权交回调用方，调用方随后 `exit(0)`——读到的
/// 就是"零输出 + 退出码 0"，那正是本文件 `--recipe-validate` 一处注释与 `--help` 的
/// EXIT CODES 一起禁止的形状。那份诚实此前只补在两个调用点上（`--list-projects`、
/// `--recipe-validate`），其余 ~27 个调用点各自都要记得拒绝，而"记得"就是它的反面：
/// 漏一个就是一条能报成功的空答案。现在拒绝写在收口点自己身上，任何现在或将来的
/// 调用点都不可能用零输出换到退出码 0。
/// 两处手写站点（上面点名的那两条）形状与用词都不动：它们的编码器是 `JSONEncoder`，
/// 与这里那台 `JSONSerialization` 不是同一台，外层已经先一步拒绝，走不到这一支。
private func writeJSON(_ object: [String: Any], to handle: FileHandle = .standardOutput) {
    guard let line = AgentText.jsonLine(object) else {
        let refusal = AgentText.jsonLine([
            "command": cliCommandLabel,
            "encodeFailed": true,
            "error": "the report this process built could not be encoded for output — nothing was published",
            "next": "re-run the same call; if it repeats, this is a daemon-side output defect, not a verdict about the thing asked for"
        ]) ?? "glasspaned: the report could not be encoded and nothing was published (command: \(cliCommandLabel))\n"
        FileHandle.standardError.write(Data(refusal.utf8))
        exit(1)
    }
    handle.write(Data(line.utf8))
}

/// 现在这一次调用报出去时该说自己叫什么：收口点的拒绝用它命名"哪条命令没了输出"。
/// 它取的是分发前数出来的那一条命令名（多于一条时那一次已经先被 64 拒掉了），
/// 所以 27 个调用点一个都不必自己设置它。
private var cliCommandLabel = "glasspaned"


// MARK: - Onboarding (R36: permission guidance)

private func runGrantAccessibilityFlow() {
    if AXIsProcessTrusted() {
        // 这一句的主语必须是本进程：`AXIsProcessTrusted()` 问的是"现在跑这条命令的这
        // 个进程"有没有席位，而 `--help` 与 `--permissions` 都写明了它不是 daemon 的席位
        // （daemon 的读数由 daemon 自己答）。从前这里替 daemon 宣布"ready to attach"，
        // 于是量到的一件事被写成另一件事的结论。
        print("accessibility permission is granted to **this process** — the daemon's own seat is a separate measurement: read it with `\(DaemonInvocation.command) --permissions` (or the `hello` identity of a running daemon).")
        return
    }
    // Show the system prompt anchored to this process, and open the pane.
    let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    let promptOptions = [promptKey: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(promptOptions)
    openPrivacyPane()
    print("Waiting for accessibility permission (System Settings > Privacy & Security > Accessibility)...")
    // §11.4 教训写进文案：勾"终端"= 借来的席位，launchd/开机形态会失效。
    // 本命令在 daemon 自身上下文运行，列表里那条 glasspaned 才是正主。
    let selfPath = Bundle.main.executablePath ?? CommandLine.arguments[0]
    print("Enable the entry for the **daemon binary itself** — \(selfPath)")
    print("(do NOT enable the terminal instead: that seat is borrowed from the launcher and breaks under launchd and at boot;")
    print(" if the entry is absent, run: \(DaemonInvocation.command) --request-permission accessibility, which lands the grant on the daemon identity)")
    let pollIntervalSeconds: UInt32 = 1
    let timeoutSeconds = 300
    var waited = 0
    while waited < timeoutSeconds {
        if AXIsProcessTrusted() {
            print("Accessibility permission granted to **this process** — the daemon's own seat stays a separate measurement: `\(DaemonInvocation.command) --permissions`.")
            return
        }
        sleep(pollIntervalSeconds)
        waited += Int(pollIntervalSeconds)
    }
    print("Timed out after \(timeoutSeconds)s waiting for accessibility permission.")
    print("Re-run: \(DaemonInvocation.command) --grant-accessibility  (the daemon requires this permission to observe and drive apps.)")
    exit(1)
}

private func openPrivacyPane() {
    let paneURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = [paneURL]
    do {
        try process.run()
    } catch {
        // Opening the pane is best-effort; the system prompt above is the
        // primary path.
    }
}

// MARK: - Onboarding (P1 §3: screen recording permission)

private func openScreenRecordingPane() {
    let paneURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = [paneURL]
    do {
        try process.run()
    } catch {
        // Best-effort; the system authorization dialog is the primary path.
    }
}

private func runCheckScreenPermission(_ probe: ScreenCapturePermissionProbe) {
    print(probe.state.rawValue)
}

private func runGuideScreenPermission(_ probe: ScreenCapturePermissionProbe) -> ScreenCapturePermissionState {
    switch probe.state {
    case .granted:
        print("screen recording permission already granted — no action needed.")
        return .granted
    case .notDetermined, .denied, .unverifiable:
        // Option (b) for the unreachable-denial defect: `ScreenCapturePermissionProbe.state`
        // is a boolean preflight (`CGPreflightScreenCaptureAccess()` returns true/false; see
        // ScreenCapturePermission.swift) — it yields `.granted` or `.unverifiable` and can
        // never yield `.denied`. The SDK offers no call that separates granted / denied /
        // not-determined for screen recording, so a denial is not something this command
        // measures. The old separate `.denied` arm printed an outright-denial sentence as if
        // it had read one; that arm was unreachable AND it lit an indicator from an inference,
        // violating the core rule. Both not-granted readings now report only what was actually
        // measured: preflight came back false, i.e. "has not been granted yet".
        // `.notDetermined` / `.denied` stay in the switch because the seat model still names
        // them (a reading this probe cannot take); the arm a probe-produced value reaches is
        // `.unverifiable`, and every one of them prints the same measured sentence.
        print("Screen recording permission has not been granted yet. A system authorization dialog is being requested now.")
        let outcome = probe.guideAccess()
        openScreenRecordingPane()
        if outcome == .granted {
            print("Screen recording permission granted.")
        } else {
            print("Screen recording is still not granted after the request — this run measured no decision, so it is not reported as a denial. Enable the entry for this app under System Settings > Privacy & Security > Screen Recording, then re-run: \(DaemonInvocation.command) --check-screen-permission")
        }
        return probe.state
    }
}

// MARK: - Signals

/// SIGINT/SIGTERM 的等待集。在主线程、任何 daemon 线程创建**之前**用它做一次
/// pthread_sigmask(SIG_BLOCK)（见入口处的遮罩点），此后所有线程（CGEvent 后台
/// runloop、probe accept、per-client、GCD worker）都继承屏蔽，信号在进程内只会
/// 以 pending 形式存在——唯一的消费点就是 sigwait 线程，送达是确定性的；
/// waiter 启动前到达的信号同样不丢。注意：不能对这些信号设 SIG_IGN，忽略的
/// disposition 不进 pending 队列，sigwait 将永远收不到。
var shutdownSignalSet: sigset_t = {
    var set = sigset_t()
    sigemptyset(&set)
    sigaddset(&set, SIGINT)
    sigaddset(&set, SIGTERM)
    return set
}()

/// Which socket files the shutdown waiter may unlink, decided **at signal time**.
///
/// The waiter thread is created the moment the mask goes on (see `startShutdownWaiter`'s
/// call site), which is before either listener exists — so it cannot take a snapshot of
/// the paths. It reads this registry instead, and a path is added only by the code that
/// actually bound it: "只清无主名字" (A-18) is precisely the rule a pre-bind snapshot
/// would break, since an instance that loses the name to an incumbent must never unlink
/// the winner's socket file.
private final class ShutdownSocketRegistry {
    private let lock = NSLock()
    /// 名字 + 登记那一刻的 inode。只按名字删是本轮修的缺陷：`--force-socket` 的成文
    /// 语义是"旧实例继续活着，但失去这个 socket 名"，于是前任手里这个字符串与继任正在
    /// 监听的那个 socket 是**同一个名字、不同的 inode**——前任后来收到 SIGTERM 时按名字
    /// unlink，删掉的是继任的监听点：进程还在、accept 还在跑、按名字再也连不上。
    private var entries: [(path: String, inode: SocketInode)] = []

    /// 登记"这个名字是我刚刚 bind 出来的"。inode 当场取（`lstat`：调用点就在 bind 成功
    /// 之后，此刻名字还归本次监听者）。取不到 ⇒ 不登记：宁可不删，也不删别人正在用的。
    func register(_ path: String) {
        guard let inode = SocketNameOwnership.currentInode(atPath: path) else { return }
        lock.lock()
        defer { lock.unlock() }
        if !entries.contains(where: { $0.path == path }) { entries.append((path, inode)) }
    }

    var current: [(path: String, inode: SocketInode)] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

private let shutdownSockets = ShutdownSocketRegistry()

private func blockShutdownSignalsEarly() {
    // Writes to a socket whose peer has closed raise SIGPIPE by default and
    // would kill the daemon. Ignore it so write() returns EPIPE and the
    // connection is torn down cleanly (seen on real devices when a client
    // disconnects mid-operation).
    _ = signal(SIGPIPE, SIG_IGN)
    // R6-12: an **inherited** SIG_IGN must not make the daemon unkillable. POSIX job
    // control sets SIGINT (and SIGQUIT) to ignore for background asynchronous
    // commands, and a child inherits that disposition — so a daemon started from
    // `nohup … &`, or from any script the same way, came up with SIGINT ignored.
    // An ignored signal is never queued as pending, which means `sigwait` cannot
    // receive it: the shutdown thread existed, waited correctly, and simply never
    // woke. Measured that way — the gate was green standalone and red inside a
    // background chain, at 0.6 load per core, with the socket files still on disk
    // (`sigwait 未消费信号`), i.e. this was never a timing or load problem.
    // Reset to default before blocking so the mask, not the parent shell, decides
    // how these two are delivered. SIGPIPE stays ignored on purpose above: there
    // the point is that write() returns EPIPE instead of killing us.
    _ = signal(SIGINT, SIG_DFL)
    _ = signal(SIGTERM, SIG_DFL)
    pthread_sigmask(SIG_BLOCK, &shutdownSignalSet, nil)
}

/// SIGTERM/SIGINT 收尾（P6 §11 项⑥ + §11.1 归因修正）。DispatchSource 形态的
/// 三个真机坑：(1) 信号源不作显式持有，安装完即被 ARC 释放、handler 永不触发
/// ——此前本机"换专用队列仍哑火"的最小复现正是栽在这一条上，"任意队列都失效"
/// 的归因不成立，特此更正；(2) 挂 `.main` 队列时 accept() 阻塞主线程、主队列
/// 永不泵；(3) 收尾若调 `server.cleanup()`，它会 close 正被 accept() 使用的
/// fd——跨线程 close 有 fd 复用竞态。sigwait 形态三条全免疫：遮罩继承送达确
/// 定、收尾跑在普通线程上下文；这里只 unlink socket 文件、不关在用的 fd，
/// 与正常退出留下的现场一致。运维不再需要 kill -9。
/// 两条本轮补上的口径（同一形态不动，sigwait 的三条真机结论仍然成立）：
/// · unlink 要按 inode 认主。`--force-socket` 的成文语义是"旧实例继续活着，但失去这个
///   socket 名"，于是前任握着与继任正在监听的那个 socket **同名、不同 inode** 的字符串；
///   从前这里按名字删，删掉的是继任的监听点——进程还在、accept 还在跑、按名字再也连不上，
///   `liveness` 回 `.noListener`。名字不是自己 bind 的那个就留在原地，退出码仍是 0：
///   本次实例确实干净地收尾了，"没删"是一次测量，不是一次失败。
/// · 被信号打断的 act 不会留下档案，所以那一份"少了一条证据"必须由日志具名说出那个
///   operationId。调用方那一侧本来就会收到连接被掐断，这一句是给读日志的人的。
private func startShutdownWaiter(registry: ShutdownSocketRegistry, inFlightAct: @escaping () -> String?) {
    Thread.detachNewThread {
        var signalNumber: Int32 = 0
        while true {
            let code = sigwait(&shutdownSignalSet, &signalNumber)
            guard code == 0 else { continue }
            for entry in registry.current {
                let removal = SocketNameOwnership.removeIfOurs(recorded: entry.inode, atPath: entry.path)
                if removal.isRemoved {
                    continue
                }
                // 与 `EngineLog` 同口径的例外：quiet 会把"名字没删"整个吞掉，而那正是
                // 运维最需要看见的一种现场（与上面 probe socket 那一条同一个先例）。
                // 三态里剩下的两态各自说一句（S2-2）：删不掉那句必须带 errno——它说的
                // 是"这个名字还指着我"，与"这个名字已经不是我的"正好相反。
                FileHandle.standardError.write(Data(
                    "glasspaned: \(removal.line(for: entry.path))\n".utf8
                ))
            }
            if let abandoned = inFlightAct() {
                let line = "glasspaned: the shutdown signal arrived while operation \(abandoned) held the "
                    + "operation right; that operation's evidence pack was never archived, so its absence "
                    + "from the archive is an interrupted run, not a run that produced nothing\n"
                FileHandle.standardError.write(Data(line.utf8))
            }
            exit(0)
        }
    }
}

// MARK: - Entry

private let parseResult = parseArguments(CommandLine.arguments)
private let options: Options
switch parseResult {
case .help:
    printUsage()
    exit(0)
case .error(let message):
        FileHandle.standardError.write(Data("glasspaned: \(message)\n".utf8))
        printUsage()
        exit(64)
case .errorCode(let message, let code):
        FileHandle.standardError.write(Data("glasspaned: \(message)\n".utf8))
        exit(code)
case .parsed(let parsed):
    options = parsed
}

// MARK: - One invocation, one command

/// 这一次调用请求了哪些**命令**。分发一直是一条 first-match 的 `if` 链，所以从前
/// 要两条时它跑第一条、对其余一个字不说地跳过、还退 0——本机在 HEAD 上实测过
/// `glasspaned --state-dir <tmp> --version --evidence-stats`：只有版本号，退出码 0。
/// 读 rc 的人（脚本、CI、agent）拿到的是"这一条成了"，而它连第二条都没答。
/// 这里把名单数出来，多于一条时在**任何一条跑出去之前**按用法错误（64）拒绝，
/// 并把两条都点名；`--help` 的 64 段同步说这条。
private func requestedCommands(_ options: Options) -> [String] {
    var names: [String] = []
    if options.printVersion { names.append("--version") }
    if options.grantAccessibility { names.append("--grant-accessibility") }
    if options.checkScreenPermission { names.append("--check-screen-permission") }
    if options.guideScreenPermission { names.append("--guide-screen-permission") }
    if options.checkInputPermission { names.append("--check-input-permission") }
    if options.checkAccessibility { names.append("--check-accessibility") }
    if options.permissionsJSON { names.append("--permissions") }
    if options.requestPermission != nil { names.append("--request-permission") }
    if options.checkDeveloperTools { names.append("--check-developer-tools") }
    if options.listProjects { names.append("--list-projects") }
    if options.activeProjectId != nil { names.append("--active-project") }
    if options.projectPrune { names.append("--project-prune") }
    if options.projectRemoveId != nil { names.append("--project-remove") }
    if options.recipeValidate != nil { names.append("--recipe-validate") }
    if options.approvalAudit { names.append("--approval-audit") }
    if options.approvalVerify { names.append("--approval-verify") }
    if options.pruneEvidence { names.append("--prune-evidence") }
    if options.evidenceStats { names.append("--evidence-stats") }
    return names
}

let requestedCommandNames = requestedCommands(options)
if requestedCommandNames.count > 1 {
    FileHandle.standardError.write(Data((
        "glasspaned: more than one subcommand was requested (\(requestedCommandNames.joined(separator: ", "))) "
        + "— this binary answers exactly one per invocation, so it ran none of them. Name one, "
        + "or run them one at a time."
    ).utf8 + Data("\n".utf8)))
    printUsage()
    exit(64)
}
// 收口点的那份拒绝报文用它命名是哪条命令没了输出（一条命令时就是那一条；
// 起服务时没有命令名，保持 `glasspaned`）。
cliCommandLabel = requestedCommandNames.first ?? "glasspaned"

// 一枚修饰旗标归谁读——两种形态共用同一份去处说明，写两遍就会漂成两套答案。
private enum FlagOwnership {
    /// 维护类修饰旗标 ↔ 那条真的读它们的命令。
    static let maintenance = "--older-than and --project belong to --prune-evidence, "
        + "--dry-run to --project-prune/--project-remove/--prune-evidence"
    /// 服务形态那批旗标 ↔ "这一趟得真的在起服务"。
    static let serviceOnly = "--no-probe, --no-c33, --socket-path, --probe-socket-path, "
        + "--force-socket, --force-probe-socket and --unattended-window only mean something "
        + "when this run serves the socket"
}

// 范围检查现在对**两种形态**都跑。从前它整支写在 `if let oneShotCommand` 里面，于是"没有
// 命名任何一次性命令"的那一趟（也就是 daemon 形态）从来没有资格被检查：本机实测
// `glasspaned --state-dir X --older-than 7 --dry-run` 起了服务、打了 `listening on`、SIGTERM
// 后 rc 0、stderr 零字节，而同一枚 `--older-than` 配 `--list-projects` 是 64 + 整块 usage。
// 三条问的都是"按年龄删多久以前的证据"，两条入口两套答案——按 rc 分叉的调用方只能猜。
let oneShotCommand = requestedCommandNames.first
let allowedForThisRun: Set<String>
let scopeSubject: String
if let oneShotCommand {
    allowedForThisRun = OneShotFlagScope.allowedModifiers(for: oneShotCommand)
    scopeSubject = oneShotCommand
} else {
    allowedForThisRun = OneShotFlagScope.serviceFormModifiers
    scopeSubject = "this run (it names no subcommand, so it serves the socket)"
}
// 一次性形态 + 服务形态旗标同现，或服务形态里混进只有某条命令才读的旗标：那几枚在这趟
// 里没有任何读者。这里逐条点名并拒绝（用法错误 64 + 整块 usage，与上面"一次要两条
// 命令"那支同一口径：都是这一串 argv 本身不成立，而它一条也没跑）。
let refused = OneShotFlagScope.refused(options: options, allowed: allowedForThisRun)
if !refused.isEmpty {
    let allowed = allowedForThisRun.sorted()
    // 这一整段是一句话，逐段 `+=` 只是为了让类型检查在预算内走完：前面那一支十几个
    // `+` 连成的式子在本仓的 Swift 6.2 工具链上是 "unable to type-check this expression
    // in reasonable time"（`swift build --package-path engine` 在 glasspaned 那一步直接
    // 失败），整包编译不过。措辞逐字未动。
    var message = "glasspaned: \(refused.joined(separator: ", ")) "
    message += (refused.count == 1 ? "is" : "are") + " not read by \(scopeSubject) — "
    if let oneShotCommand {
        message += "this invocation mixes a one-shot subcommand with service-form or "
            + "other-command modifiers, so nothing those flags ask for would have happened, "
            + "and it ran none of them. \(oneShotCommand) reads "
    } else {
        message += "this invocation names no subcommand at all, so nothing that reads "
            + "those flags is going to run: the daemon would come up and none of what they "
            + "ask for would happen. A run that only serves the socket reads "
    }
    message += (allowed.isEmpty ? "no modifier flags at all" : "only " + allowed.joined(separator: ", "))
    message += " besides these. Next step: drop "
    message += refused.joined(separator: ", ") + ", or name the command that does read "
    message += "them (e.g. \(FlagOwnership.maintenance); \(FlagOwnership.serviceOnly))."
    FileHandle.standardError.write(Data(message.utf8 + Data("\n".utf8)))
    printUsage()
    exit(64)
}
if let oneShotCommand {
    if OneShotFlagScope.stateFreeCommands.contains(oneShotCommand), options.stateDir != nil {
        FileHandle.standardError.write(Data((
            "glasspaned: note — \(oneShotCommand) reads no state, so the --state-dir root "
            + "this run named was not consulted: nothing was read, created, tightened or "
            + "written under it."
        ).utf8 + Data("\n".utf8)))
    }
    if options.verbose {
        FileHandle.standardError.write(Data((
            "glasspaned: note — --verbose logs frames and state transitions of the "
            + "serving daemon only; \(oneShotCommand) is a one-shot report and no line "
            + "of it changed because of this flag."
        ).utf8 + Data("\n".utf8)))
    }
}

if options.printVersion {
    // 一行、一个出处、退出码 0：读的就是 `hello` 里那个 `version`。这一句不碰状态根，
    // 所以它既不会创建目录，也不会触发那次收紧扫描——与 `--permissions` 同一个道理。
    print("glasspaned \(EngineCore.buildVersion)")
    exit(0)
}

if options.grantAccessibility {
    runGrantAccessibilityFlow()
    exit(0)
}

if options.checkScreenPermission || options.guideScreenPermission {
    // P1 §3: 屏幕录制权限探针复用单例，保证两命令在同一进程内状态一致。
    let probe = ScreenCapturePermissionProbe()
    if options.checkScreenPermission {
        runCheckScreenPermission(probe)
        exit(0)
    }
    // `--guide-screen-permission` 的退出码与 `--request-permission` 同一口径：它说的
    // 是这个席位**读成了什么**，不是"这条命令跑完了"。从前它打印"still not granted"之后
    // 退 0，按 rc 分叉的脚本就把一次没批下来的引导读成了成功。
    let guided = runGuideScreenPermission(probe)
    exit(guided == .granted ? 0 : 1)
}

if options.checkDeveloperTools {
    // P6 §7 修订：开发者工具/调试能力的三态**受限真探测**——用户唯一的动作是
    // 勾选系统面板，检测/复验/机器消费全部由此命令承担。
    let probe = DebugCapabilityProbe()
    let payload = probe.jsonPayload()
    writeJSON(payload)
    // 三档分三个号。从前这里是 `granted ? 0 : 1`，于是"探测压根没跑成"（工具链不在位、lldb
    // 那一臂超时）与"系统明确拒绝这一席"回同一个 1——按 rc 分叉的调用方拿到的是一次它没做过的
    // 判决，而产品唯一的红线就是不许把没量到的写成量到的（2026-11-05 记账）。
    // 读码方不受影响：非零仍是"这一席没成"，只是多出一档能自己说是为什么。
    switch payload["verdict"] as? String {
    case "granted": exit(0)
    case "denied": exit(1)
    // `verdict` 读不出来＝这份报文自己坏了，同样不能替系统答"被拒"。
    default: exit(5)
    }
}
if options.checkInputPermission {
    // P2 §17.2 真机冒烟前置：C33 输入监控 TCC 状态对外如实输出
    // （granted | unverifiable——一枚预检布尔说不出"没问过 / 问过挂着 / 问过被拒 / 上次被拒"，
    // 所以没量到授权时只能说"未验证"，不能说"未请求"）。取值表由
    // `DaemonPermissionVocabularyTests` 与 `--help` 钉在一起：那张表是 agent 与冒烟脚本
    // 据以分叉的契约，写一个探针打印不出来的词，比不写更坏。
    let probe = InputMonitoringPermissionProbe()
    print(probe.state.rawValue)
    exit(0)
}

if options.checkAccessibility {
    // AX 只有布尔可见性（无 denied 查询接口），如实输出两态。
    print(permissionProbes.accessibility.displayStatus().rawValue)
    exit(0)
}

if options.permissionsJSON {
    // 载荷与判据都在库里（`PermissionSeatReport`）：这一面从前无条件退 0，四个席位
    // 里三个没批也报"跑成功了"，而它既不给 `next` 也不给补救命令——本文件其它 27 个
    // 机器可读出口都带 `next`。现在退出码说的是**这一面测得到的那三个席位读成了什么**
    // （与下面 `--check-developer-tools` 那一支同一规矩），开发者工具那一位不参与判决、
    // 也不被折成拒绝：这一面从没测过它，它拿到的是一条实测命令 `--check-developer-tools`。
    let snapshot = permissionProbes.snapshot()
    let nonce = "\(Int(Date().timeIntervalSince1970))"
    let payload = PermissionSeatReport.payload(
        subject: snapshot.subject, statuses: snapshot.statuses, nonce: nonce
    )
    writeJSON(payload)
    exit(PermissionSeatReport.exitCode(snapshot.statuses))
}

if let kind = options.requestPermission {
    // 以**本进程身份**申请：调用方（设置面板）经 launchctl submit 起一次性
    // 任务，避免面板成为责任父进程、把席位记到面板 app 头上（P1 v1.2 §11.2）。
    let status = permissionProbes.request(kind)
    let snapshot = permissionProbes.snapshot()
    var payload = permissionSnapshotJSON(snapshot)
    payload["requested"] = kind.cliValue
    payload["requestedStatus"] = status.rawValue
    if status != .granted {
        // 没批下来的那一位要说得出下一步：开哪一扇系统面板、用什么命令再问一次。
        payload["pane"] = PermissionGuide.systemPaneURL(for: kind)
        payload["next"] = kind == .developerTools
            ? "\(DaemonInvocation.command) --check-developer-tools — this seat has no public query API, so the ask itself answers nothing; the probe is the measurement"
            : "re-read with `\(DaemonInvocation.command) --permissions`; until the seat reads granted this command keeps exiting 1, which is the reading, not a failure of the ask"
    }
    writeJSON(payload)
    // 退出码说的是**这个席位读成了什么**，不是"这条命令跑完了"：脚本按 rc 分叉，
    // 一份 denied/notDetermined/unverifiable 的报告配一个 0，读起来就是"批下来了"。
    // 同文件上面的 `--check-developer-tools` 早就按 `granted` 分叉，两条权限命令不能
    // 一个按实测退出、一个按"跑完了"退出。「问了但没答」也不是批下来——
    // notDetermined/unverifiable 同样走非 0 这一支，这里没有可以给它的 0。
    exit(status == .granted ? 0 : 1)
}

// MARK: - P1 project management commands (spec v1.4 §3)

if options.listProjects {
    let stateRoot = resolvedStateRoot(injected: options.stateDir)
    let registry = ProjectRegistry(stateRoot: stateRoot)
    // 读不回的文件一律拒答，不许回 `[]` + 退出码 0。判据在
    // `ProjectRegistry.listing()`（那里可单测），这里只负责把两种"看起来一样"的形状
    // 分开说：真没注册任何东西，和这份文件读不出注册了什么。这条命令恰是 agent 被指来
    // 回答"注册了什么"的那一条（mcp-shell 的 remedy 原文点名它），而 `ProjectRegistry.all`
    // 自己的注释就写着读回失败时不许当成空表；同一份文件在 --project-prune /
    // --project-remove 那里是拒绝覆写的（§12.3.2），读侧不该比写侧更容易蒙混。
    if case .unreadable(let reason) = registry.listing() {
        // 拒绝报文里不给 `projects`，也不给 `count`：读不开的时候这两个值都是编的，
        // 而它们恰好就是这条命令被误读成"什么都没注册"的那两个键。少给一个键，比给一
        // 个看起来像答案的零诚实。
        writeJSON([
            "command": "--list-projects", "loadFailed": true,
            "registryPath": registry.filePath,
            "error": reason,
            "next": "make the file readable again (python3 -m json.tool \(RemedyCommand.quote(registry.filePath)), or restore it from a copy), then restart the background service so it re-reads"
        ], to: .standardError)
        exit(1)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    do {
        let data = try encoder.encode(registry.all)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    } catch {
        // 编码失败与读不开是同一种"没测出来"。旧写法回 `[]` + 退出码 0，而它上面
        // 15 行刚写下"读不回的文件一律拒答，不许回 `[]` + 退出码 0"——这条命令是
        // agent 被指来回答"注册了什么"的那一条（mcp-shell 的 remedy 原文点名它），
        // 一份编码不出去表同样是"看不见"，不是"没有"。走与 `.unreadable` 同一条
        // stderr 拒绝 + exit 1：不给 `count`，不给 `projects`。
        // `error` 说的是本进程真的测到的一件事（表读进来了，但这份表没能编码出去），
        // 不冒充"文件读不开"——那句会是另一句假话：键名必须与事实同源。消费侧
        // （面板的「注册表读不开」文案、agent 会去跑的 `python3 -m json.tool`）都按
        // `loadFailed` 的意思行动，而这里文件是读得开的，坏的这一次是输出。
        writeJSON([
            "command": "--list-projects", "encodeFailed": true,
            "registryPath": registry.filePath,
            "entriesRead": registry.count,
            "error": "the registry this process read (\(registry.count) entries) could not be encoded for output (\(error)) — nothing was listed",
            "next": "this process read \(registry.count) entries out of the file, so the bytes parse — the fault is on this daemon's output side (re-run `python3 -m json.tool \(RemedyCommand.quote(registry.filePath))` to confirm the file itself is intact and check the daemon's version); nothing this command held was published"
        ], to: .standardError)
        exit(1)
    }
    exit(0)
}

if let activeId = options.activeProjectId {
    let stateRoot = resolvedStateRoot(injected: options.stateDir)
    let registry = ProjectRegistry(stateRoot: stateRoot)
    // R2-16 / R6-06：这条命令从来没有写过任何状态——ProjectRegistry 没有 active
    // 字段，冻结的协议方法表里也没有"设置活跃项目"的方法。旧输出把 projectId 与
    // displayName 原文拼成一行确认 + 退出码 0，读起来像一次成功的状态变更（P6 §11
    // 专门审过的幻影控制形状），所以这里如实输出**核验报告**并显式
    // stateChanged=false；displayName 是 agent 自撰内容，只能经 JSON 转义出口离开
    // 进程（R5-03）。
    //
    // 读不开的 projects.json 回答不了"`<id>` 注册了吗"。`registry.get` 对
    // 「没有这条 id」和「文件读不出所以什么都看不见」回的都是 nil，而旧代码把两者
    // 一起写成 `found:false` + "no project … is registered" + exit 1：后一种情况下
    // 那句缺席是本进程编出来的（判据与 --list-projects 同源，见
    // `ProjectRegistry.listing()`）。所以先问一次"这张表读得开吗"，读不开就走
    // loadFailed 拒绝形状——不给 `found` 这个键，因为"没找到"在这里同样没被测量。
    if case .unreadable(let reason) = registry.listing() {
        writeJSON([
            "command": "--active-project",
            "loadFailed": true,
            "stateChanged": false,
            "projectId": activeId,
            "registryPath": registry.filePath,
            "error": reason,
            "next": "make the file readable again (python3 -m json.tool \(RemedyCommand.quote(registry.filePath)), or restore it from a copy), then re-run this verification; until then nothing here can say whether \(activeId) is registered"
        ], to: .standardError)
        exit(1)
    }
    guard let entry = registry.get(activeId) else {
        writeJSON([
            "command": "--active-project",
            "found": false,
            "stateChanged": false,
            "projectId": activeId,
            "registryPath": registry.filePath,
            "error": "no project \(activeId) is registered",
            "next": "\(DaemonInvocation.command) --list-projects"
        ], to: .standardError)
        // §12.3.1 给"未注册 id"定的那一号是 3，`--project-remove` 同一条判据也是 3；这一支从前回 1，
        // 于是同一个事实（这个名字这台机器没注册过）在两条命令上是两个答案，按 rc 分叉的脚本
        // 只能把其中一条读成"命令本身坏了"（2026-11-04 候选 B）。1 留给"表读不开/写没落盘"。
        exit(3)
    }
    writeJSON([
        "command": "--active-project",
        "found": true,
        "stateChanged": false,
        "projectId": entry.projectId,
        "displayName": entry.displayName,
        "bundleId": entry.bundleId ?? NSNull(),
        "evidenceStoragePath": entry.evidenceStoragePath ?? NSNull(),
        "registryPath": registry.filePath,
        "note": "this command only verified that the projectId is registered; glasspaned keeps no active-project state, so nothing was selected or written. To archive subsequent operations under this project, call attach/gp_attach with projectId=\(entry.projectId)."
    ])
    exit(0)
}

// MARK: - P1 §12.3.1 registry write surface (prune test residue / remove one entry)

/// 注册表的两条写入命令。它们从前**根本不存在**，而面板一直在调：daemon 回
/// `unknown argument` + 退出码 64，面板把那段帮助文本读成 `matched = 0`，于是当着一屏
/// "N 条注册项指向系统临时目录"回一句"没有需要清理的测试残留项目"。这里把缺的
/// 那一半补上，字段与退出码按 §12.3.1 的表来。
///
/// 三条不能弯的口径：
///  1. 判据只有一份（`LocalArchive.isTestResidue`），面板的预览表与 `--dry-run`
///     用的是同一个函数，不留第二处"什么算残留"；
///  2. `pruned` 是**写成功且读回确认已消失**的条数，不是命中条数——把命中当删除数
///     就是在你问"删了多少"时撒谎；
///  3. 两条都认 `--dry-run`。带它却不预览、直接真删，是面板"先看清单再动手"承诺的反面。
private func runProjectPrune(options: Options) -> Never {
    let stateRoot = resolvedStateRoot(injected: options.stateDir)
    let registry = ProjectRegistry(stateRoot: stateRoot)
    let dryRun = options.pruneDryRun
    let before = registry.all

    if registry.loadFailed {
        // 读不回的文件一律拒绝覆写（§12.3.2 / A-1 同源）：自动重读会丢掉本次写入，
        // 照旧覆写会丢掉文件里的真条目，两个方向都是无声丢数据。
        // 载荷在库里（`pruneUnreadableAtLoadPayload`），因为它从前在这份文件里手拼，
        // 顺手写了 `total/matched/pruned/remaining/projects` 五个 0——`all` 之所以是空的
        // 正是因为什么都读不到，那一句等于同时说"看不见这张表"和"表里一条也没有"，而
        // `matched: 0` 会被面板念成"没有需要清理的测试残留项目"。
        writeJSON(ProjectRegistry.pruneUnreadableAtLoadPayload(
            dryRun: dryRun, registryPath: registry.filePath
        ), to: .standardError)
        exit(1)
    }

    let hits = before.filter { LocalArchive.isTestResidue($0) }
    var failures: [[String: String]] = []
    if !dryRun {
        for entry in hits {
            do {
                _ = try registry.remove(entry.projectId)
            } catch {
                failures.append([
                    "projectId": entry.projectId,
                    "reason": (error as? GPError)?.message ?? error.localizedDescription,
                ])
            }
        }
    }

    // 读回校验：报出去的数字来自盘上现在真的有什么，不来自刚才那几次调用的返回值。
    let verified = ProjectRegistry(stateRoot: stateRoot)
    let stillRegistered = Set(verified.all.map { $0.projectId })
    let prunedIds = dryRun ? [] : hits.map(\.projectId).filter { !stillRegistered.contains($0) }
    let pruned = prunedIds.count
    let failedCount = dryRun ? failures.count : hits.count - pruned
    if let refusal = ProjectRegistry.pruneReadBackRefusal(
        total: before.count,
        matched: hits.count,
        dryRun: dryRun,
        registryPath: registry.filePath,
        readBackLoadFailed: verified.loadFailed
    ) {
        // 判据与载荷本身都在库里（`ProjectRegistry.pruneReadBackRefusal`），因为那份形状
        // 要有闸：它不写 `remaining`/`projects` —— 这条分支说的是"看不见这张表"，不能
        // 同时报"表里剩 0 条"。条件从前是 `verified.loadFailed && !dryRun`，于是只有真删
        // 会拒绝，而 `--dry-run` 恰恰是面板用来预览的那一条：预览继续走到下面，把
        // `remaining: verified.all.count` 从一个第二次加载就失败的文件里数成 0，还对一次
        // 失败的加载断言那次加载没失败。看不见与模式无关，两种模式同一条判据。
        writeJSON(refusal, to: .standardError)
        exit(1)
    }

    let detail: [[String: Any]] = hits.map {
        ["projectId": $0.projectId, "displayName": $0.displayName,
         "bundleId": $0.bundleId, "evidenceStoragePath": $0.evidenceStoragePath ?? NSNull()]
    }
    writeJSON([
        "command": "--project-prune", "dryRun": dryRun, "loadFailed": false,
        "total": before.count, "matched": hits.count, "pruned": pruned,
        "prunedProjectIds": prunedIds, "failed": failedCount, "failures": failures,
        "remaining": verified.all.count, "projects": detail,
        // 真删掉过东西才谈重启：一次预览没有改任何东西，报"要重启"是凭空造一个待办。
        "requiresDaemonRestart": pruned > 0,
        "registryPath": registry.filePath,
    ])
    // 命中 5 条只删掉 3 条即为 1（§12.3.1）：部分成功不许读成全成就。
    exit(failedCount > 0 ? 1 : 0)
}

private func runProjectRemove(projectId: String, options: Options) -> Never {
    let stateRoot = resolvedStateRoot(injected: options.stateDir)
    let registry = ProjectRegistry(stateRoot: stateRoot)
    let dryRun = options.pruneDryRun
    let before = registry.all

    if registry.loadFailed {
        // 同一把尺子：读不到的表回答不了"这条 id 在不在"。从前这里写
        // `found:false, wouldRemove:false, remaining:0`，是在替一张打不开的文件宣布缺席，
        // 而 `--active-project` 对同一个事实早已拒绝给 `found` 这个键。
        writeJSON(ProjectRegistry.removalUnreadableAtLoadPayload(
            projectId: projectId, dryRun: dryRun, registryPath: registry.filePath
        ), to: .standardError)
        exit(1)
    }

    let found = before.contains { $0.projectId == projectId }
    if dryRun {
        // 预览面：`--dry-run` 带着却不预览、直接真删，是面板承诺的反面。
        writeJSON([
            "command": "--project-remove", "dryRun": true, "loadFailed": false,
            "found": found, "wouldRemove": found, "removed": false,
            "remaining": found ? before.count - 1 : before.count,
            "projectId": projectId, "registryPath": registry.filePath,
        ])
        exit(found ? 0 : 3)
    }

    guard found else {
        writeJSON([
            "command": "--project-remove", "dryRun": false, "loadFailed": false,
            "found": false, "removed": false, "remaining": before.count,
            "projectId": projectId, "registryPath": registry.filePath,
            "error": "no project \(projectId) is registered",
            "next": "\(DaemonInvocation.command) --list-projects"
        ], to: .standardError)
        exit(3)   // §12.3.1：未知 id → 3
    }

    do {
        _ = try registry.remove(projectId)
    } catch let error as GPError {
        writeJSON([
            "command": "--project-remove", "dryRun": false, "loadFailed": false,
            "found": true, "removed": false, "remaining": before.count,
            "projectId": projectId, "registryPath": registry.filePath,
            "code": error.code.rawValue, "error": error.message,
        ], to: .standardError)
        exit(1)
    } catch {
        writeJSON([
            "command": "--project-remove", "dryRun": false, "loadFailed": false,
            "found": true, "removed": false, "remaining": before.count,
            "projectId": projectId, "registryPath": registry.filePath,
            "error": error.localizedDescription,
        ], to: .standardError)
        exit(1)
    }

    let verified = ProjectRegistry(stateRoot: stateRoot)
    // 判据在 `ProjectRegistry.removalVerdict`（那里可单测）：读不回时 `all` 是空的，
    // 于是裸的 `!all.contains(…)` 恒为真——这条命令会在"根本看不见盘"的情况下报一次
    // 成功并退 0。`runProjectPrune` 对同一种状况是 exit(1)（§12.3.2 同源），写侧两条
    // 命令不能一个拒、一个报喜。这里不给 remaining：读不回时任何条数都是编的。
    let verdict = verified.removalVerdict(projectId: projectId)
    if !verdict.answerable {
        writeJSON([
            "command": "--project-remove", "dryRun": false, "loadFailed": true,
            "found": true, "removed": false,
            "projectId": projectId, "registryPath": registry.filePath,
            // 盘与 daemon 内存此刻已经不一致，重启确实需要——这里不夸大。
            "requiresDaemonRestart": true,
            "error": verified.unreadableReport ?? "the registry cannot be read back after the write",
            "next": "make the file readable again (python3 -m json.tool \(RemedyCommand.quote(registry.filePath)), or restore it from a copy) and restart the daemon"
        ], to: .standardError)
        exit(1)
    }
    let gone = verdict.removed
    writeJSON([
        "command": "--project-remove", "dryRun": false,
        "loadFailed": verified.loadFailed,
        // `removed` 说的是盘上现在真的没有它了，不是"remove() 没抛异常"。
        "found": true, "removed": gone, "remaining": verified.all.count,
        "projectId": projectId, "registryPath": registry.filePath,
        "requiresDaemonRestart": gone,
    ])
    exit(gone ? 0 : 1)
}

if options.projectPrune {
    runProjectPrune(options: options)
}

if let projectId = options.projectRemoveId {
    runProjectRemove(projectId: projectId, options: options)
}

if let recipePath = options.recipeValidate {
    let fm = FileManager.default
    guard fm.fileExists(atPath: recipePath) else {
        // 手拼 JSON 的旧形状会把未转义的路径直接吐出去，口径改走同一转义出口
        // （R5-03）；{"valid":…,"errors":[…]} 的对外形状与退出码不变。
        writeJSON(
            ["valid": false, "errors": ["file not found: \(recipePath)"], "path": recipePath],
            to: .standardError
        )
        exit(2)
    }
    guard let data = fm.contents(atPath: recipePath) else {
        writeJSON(
            ["valid": false, "errors": ["cannot read: \(recipePath)"], "path": recipePath],
            to: .standardError
        )
        exit(2)
    }
    let result = RecipeLoader.validate(data)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    // 与 `--list-projects` 同一条规矩：结论算出来了却发不出去，是一次**没交出的答案**，
    // 不是"recipe 有效"。旧写法在 encode 失败时什么都不写、还按 `result.valid` 退 0——
    // 调用方读到的是"零输出 + 退出码 0"，那正是这条命令自己的帮助文本禁止的形状。
    // 拒绝报文里不给 `valid`：这道命令没把结论交出去，谈不上有效与否。
    do {
        let resultData = try encoder.encode(result)
        FileHandle.standardOutput.write(resultData)
        FileHandle.standardOutput.write(Data("\n".utf8))
    } catch {
        writeJSON([
            "command": "--recipe-validate", "encodeFailed": true,
            "path": recipePath,
            "error": "the validation result could not be encoded for output (\(error)) — no verdict was published",
            "next": "re-run the same call; if it repeats, this is a daemon-side output defect, not a verdict about the recipe"
        ], to: .standardError)
        exit(1)
    }
    exit(result.valid ? 0 : 1)
}

// MARK: - P5 approval-ledger maintenance (spec v5.0 §3.6)

if options.approvalAudit || options.approvalVerify {
    let stateRoot = resolvedStateRoot(injected: options.stateDir)
    let gate = ApprovalGate(stateRoot: stateRoot)
    // P8: a ledger whose last append never reached disk is an audit fact, so it
    // is published here rather than left in a log line — and it changes this
    // command's exit code. Scope stated exactly, because the field's honesty
    // depends on it: a one-shot verify/audit run reads the file and never
    // appends, so `gate.persistFailed` can only be nil *in this process*. The
    // run that can fail to persist is the daemon, whose gate `EngineCore` holds;
    // that instance has to surface the field on its own status face (the `hello`
    // payload / an engine method) for the fact to leave the process that knows
    // it. The keys are here so the shape of the answer does not depend on which
    // process is asked, and `ledgerPath`/`stateRoot` so a reader of either run
    // sees the file this run actually opened.
    if options.approvalVerify {
        let verdict = gate.verifyChain()
        let payload: [String: Any] = [
            "valid": verdict.valid,
            "count": gate.count,
            // R6-07: a hash chain can prove that nothing *inside* it was edited;
            // it cannot prove that its tail is still there, because a shorter
            // chain re-verifies from the same genesis. No local anchor fixes
            // that — an anchor file in a directory the same account can write is
            // deletable by exactly the party the check would catch, and claiming
            // otherwise would be a guard with no reachable refusal. What this
            // pair does give an operator or agent is the honest version: verify
            // reports where the chain ends, so a run that recorded `count` and
            // `tailHash` earlier can notice a shrinkage it cannot derive from
            // the ledger alone. The detectable attack (cut, then append a
            // spliced record) remains `valid: false`.
            "tailHash": gate.tailHash(),
            "firstBrokenIndex": verdict.firstBrokenIndex.map { $0 as Any } ?? NSNull(),
            "loadFailed": gate.loadFailed,
            // 缺席与空表是两件事（R-10）：`count: 0` 加上这一枚为 false，说的是"这一台机器
            // 现在没有这份文件"；加上它为 true，说的是"文件在，里面零条授权"。
            "ledgerPresent": gate.ledgerPresent,
            "persistFailed": gate.persistFailed ?? NSNull(),
            "ledgerPath": gate.ledgerPath ?? NSNull(),
            "stateRoot": stateRoot.path
        ]
        writeJSON(payload)
        let ok = verdict.valid && !gate.loadFailed && gate.persistFailed == nil
        if !ok && gate.loadFailed {
            FileHandle.standardError.write(
                Data("warning: ledger file exists but is corrupt; verify cannot pass\n".utf8)
            )
        }
        if let failure = gate.persistFailed {
            FileHandle.standardError.write(
                Data("warning: \(failure)\n".utf8)
            )
        }
        exit(ok ? 0 : 1)
    }
    if options.approvalAudit {
        if gate.loadFailed {
            FileHandle.standardError.write(
                Data("error: approval ledger exists but is corrupt — audit unavailable\n".utf8)
            )
            exit(1)
        }
        if let data = gate.auditJSON() {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
            exit(0)
        }
        // 台账读得开，`auditJSON()` 却交不回字节——这是"没把答案交出去"，不是"没有记录"。
        // 从前这个 `if let` 没有 else：编不出去就一个字不写，随后 `exit(0)`，与 `writeJSON`
        // 收口点刚被修掉的是同一个形状。它归不到收口点那里：`auditJSON()` 用的是
        // `JSONEncoder`，交回来的是**已经编码好的 Data**，压根没经过这条出口，
        // 所以这份拒绝必须在这一处自己说出口（用词与 `--list-projects` 的
        // `encodeFailed` 报文一致：不给 `records`，不给一条也没 audit 到的假象）。
        let ledger = gate.ledgerPath ?? "（this run resolved no ledger path）"
        writeJSON([
            "command": "--approval-audit", "encodeFailed": true,
            "recordsRead": gate.count,
            "ledgerPath": ledger,
            "stateRoot": stateRoot.path,
            "error": "the ledger this process read (\(gate.count) records) could not be encoded for output — nothing was audited",
            "next": "the file itself parses (`python3 -m json.tool \(RemedyCommand.quote(ledger))`); this is a daemon-side output defect, and no audit record was published"
        ], to: .standardError)
        exit(1)
    }
}

// MARK: - P5 evidence maintenance CLI (spec v5.0 §12)

/// `--evidence-stats` 上"这个档案柜会不会按年龄到期"那一句的读法（每日 2026-10-29 泳道 2
/// 交接的那一格：S2-3 把值备在了 `EvidenceArchiveStats.ageRetention` 里，这一面负责把它
/// **发出去**——`stats()` 有值而载荷里没有那个键，等于事实说到了半路）。
///
/// 为什么这一句必须发出来：`maxAgeDays` 在 daemon 的 CLI 上从来没有入口（`--older-than` 是
/// `--prune-evidence` 的一次性参数，不是留存配置），所以每次写都跑的那趟按年龄清理在生产里
/// 恒为空操作。`{count, totalBytes}` 两读数配上模块头那句"older than N day(s)"，读者就当成
/// 档案会按年龄自己到期——一条没人设置过的承诺。这里把唯一说得出这条的主体（这个 store
if options.pruneEvidence || options.evidenceStats {
    // 目录解析与批三 pruneEvidence 同口径：项目维度查 registry →
    // evidenceStoragePath（缺失或不合法即拒绝，不回落共享档案）；
    // 无项目维度 → 本次运行解析出的那一个状态根下的共享档案目录
    // （--state-dir 给了就是 <state-dir>/evidence，没给就是 home 默认）。
    //
    // A-07/C-06: the project dimension used to hand the stored
    // `evidenceStoragePath` straight to the store that deletes from it, while
    // `attach` had already started refusing that same stored value. Both
    // commands now go through `EngineCore.projectArchiveDirectory`, the one
    // resolver the engine uses: nothing is deleted or measured in a directory
    // the daemon would refuse to archive into, and a project that named no
    // directory of its own never gets the shared archive touched in its place.
    //
    // The store is built here, once, so the deleting pass and the reading pass
    // cannot be pointed at different archives. Omitting `--project` still means
    // the shared archive — with `--state-dir` that is `<state-dir>/evidence/`,
    // and without it this process's own per-user archive, which is exactly the
    // root every other subcommand of this run resolved. The destructive scope is
    // still named at the call site rather than folded in by an omitted argument;
    // what leaving the argument out can no longer do is point one command at a
    // directory another command is not using.
    // `EngineCore.pruneEvidence` refuses its own no-store case for exactly that
    // reason (an embedded engine that was handed no archive has no directory to
    // prune), and this branch is where the shared archive is meant to be pruned.
    // `dir` repeats the location because `EvidenceStore.directory` is
    // module-internal and the JSON output has to name what was touched.
    let stateRoot = resolvedStateRoot(injected: options.stateDir)
    let store: EvidenceStore
    let dir: String
    if let projectId = options.maintenanceProjectId {
        let registry = ProjectRegistry(stateRoot: stateRoot)
        // `registry.get` answers nil for two very different facts — "this id is not
        // in the table" and "there is no table this process can read". The old code
        // folded the second into the first and printed `"unknown project <id>"`, a
        // definite absence built from blindness (the same confusion `attach` refuses
        // through `EngineCore.requireRegistry`, and the one `--list-projects` answers
        // with `loadFailed`). The judgement is taken from
        // `ProjectRegistry.listing()`, the same source the read side uses; the
        // honest "not registered" below stays exactly as documented for a registry
        // this process *can* read.
        if case .unreadable(let reason) = registry.listing() {
            writeJSON(
                [
                    "command": options.pruneEvidence ? "--prune-evidence" : "--evidence-stats",
                    "loadFailed": true,
                    "project": projectId,
                    "registryPath": registry.filePath,
                    "stateRoot": stateRoot.path,
                    "stateChanged": false,
                    "error": reason,
                    "next": "make \(registry.filePath) readable again (`python3 -m json.tool \(RemedyCommand.quote(registry.filePath))`, or restore it from a copy), then re-run this command; while it is unreadable nothing here can say whether project \(projectId) exists, and no archive was opened or deleted"
                ],
                to: .standardError
            )
            exit(1)
        }
        guard let entry = registry.get(projectId) else {
            writeJSON(
                [
                    "error": "unknown project \(projectId)",
                    "project": projectId,
                    "stateChanged": false,
                    "next": "\(DaemonInvocation.command) --list-projects"
                ],
                to: .standardError
            )
            // 与上面 `--active-project`、下面 `--project-remove` 同一档：§12.3.1 把"这台机器没注册
            // 这个名字"定成 3。从前这里回 1，同一个事实三条命令两个答案（2026-11-04 候选 B）。
            exit(3)
        }
        switch EngineCore.projectArchiveDirectory(projectId: projectId, entry: entry) {
        case .failure(let refusal):
            // P8: the refusal is right that this project owns no archive, and the
            // shared archive it warns against is *this run's* — `<state-dir>/
            // evidence/` when `--state-dir` named a root, this process's per-user
            // folder when it did not. The engine's own sentence cannot know which,
            // so the payload names the locations this process actually opened
            // (`registryPath`, `stateRoot`, `sharedArchiveOfThisRun`) and repeats
            // the command that owns them, with the root spelled out so the agent
            // pruning it cannot be pointed at a different installation than the
            // one that refused.
            writeJSON(
                [
                    "error": refusal.message,
                    "remedy": refusal.remedy,
                    "code": refusal.code.rawValue,
                    "project": projectId,
                    "registryPath": registry.filePath,
                    "stateRoot": stateRoot.path,
                    "sharedArchiveOfThisRun": stateRoot.evidenceDirectory,
                    "next": "\(DaemonInvocation.command) --prune-evidence --older-than \(options.pruneOlderThanDays) --state-dir \(RemedyCommand.quote(stateRoot.path)) — with no --project, because that command is the surface that owns \(stateRoot.evidenceDirectory); look first with --evidence-stats and count without deleting via --dry-run",
                    "stateChanged": false
                ],
                to: .standardError
            )
            exit(1)
        case .success(let stored):
            dir = stored
            store = EvidenceStore(directory: stored)
        }
    } else {
        dir = stateRoot.evidenceDirectory
        store = EvidenceStore.at(stateRoot: stateRoot)
    }
    if options.pruneEvidence {
        // --dry-run 与真实修剪共享同一判定路径（countExpired 与 prune 同源，
        // P5 §12.2 诚实口径：输出=真实会删除的数量，非估算）。
        let removed = options.pruneDryRun
            ? store.countExpired(olderThanDays: options.pruneOlderThanDays)
            : store.prune(olderThanDays: options.pruneOlderThanDays)
        // 归档读不了的时候 `prune`/`countExpired` 只能回 0，而那句 0 不是"没有过期的"。
        // 与 --evidence-stats 同一条规矩：没测出来就写 null，并把失败原因一起发出去。
        let listFailure = store.listingFailure
        writeJSON(EvidencePruneReport.payload(
            pruned: listFailure == nil ? removed : nil,
            dryRun: options.pruneDryRun,
            project: options.maintenanceProjectId,
            dir: dir,
            listFailure: listFailure,
            failures: store.pruneFailures,
            failureTotal: store.pruneFailureTotal
        ))
        // `pruned: null` is exactly the "partly succeeded / refused" case that §the
        // usage block assigns to 1, and `--list-projects` already answers 1 for the
        // same unreadable archive. Exiting 0 here handed a caller a green answer
        // that reports it obtained nothing.
        //
        // 同一条规矩跟着删不掉的枚数走（R-15，2026-11-05）：真跑那一趟报了 7、目录里还留着 3，
        // 那不是一次成功的修剪。从前 `failed` 这一格根本不存在，调用方只能看见一个偏小的数
        // 和一个 0——与 `--project-prune` 的 `failed`/`failures` 同形之后，两条删除命令对
        // "部分成功"给出同一个答案。`--dry-run` 不删任何东西，所以它的失败数恒为 0。
        let partial = !options.pruneDryRun && store.pruneFailureTotal > 0
        exit((listFailure == nil && !partial) ? 0 : 1)
    }
    if options.evidenceStats {
        let stats = store.stats()
        // R6-08: when the archive could not be read these are not zeros, they are
        // "not obtained" — and the p6 gate's isolation precondition consumes
        // exactly this line, so a 0 here used to certify an unreadable archive.
        let unreadable = stats.listFailure != nil
        let payload: [String: Any] = [
            "count": unreadable ? NSNull() : stats.count,
            "totalBytes": unreadable ? NSNull() : stats.totalBytes,
            "listFailure": stats.listFailure ?? NSNull(),
            "project": options.maintenanceProjectId ?? NSNull(),
            "dir": dir,
            // 泳道 2 交接（S2-3）：值在引擎那一侧，这一面负责把它发出去。读不到归档时
            // 它同样要说实话——"没测出条数"与"没有年龄闸"是两件不同的事实。
            // 本轮收掉的那处重复（缺陷见 CHANGELOG）：这里曾自己实现过一份同语义的字符串，
            // 两份的字节已经分叉（"no daemon flag and no configuration path" vs "…or…"），
            // 于是同一条事实在 socket `stats()` 与 `--evidence-stats` 两个门面上印成两句话。
            // 合并说明写的就是"删掉本函数，直接转读 stats.ageRetention"——现在照做。
            "ageRetention": stats.ageRetention
        ]
        writeJSON(payload)
        // `--prune-evidence` 20 行之前对同一个事实（`listFailure != nil`）回的是 1，
        // 而 `--help` 的 EXIT CODES 把 1 定义成"被拒绝或只部分成功"。读不懂归档时
        // 这条命令报的是 `count: null` ——一次什么都没测出来的调用，退出码 0 会把
        // "拿到了统计"这句话送给只分支于 rc 的调用方。两条维护命令共用一个状态根，
        // 就必须共用一个退出码口径。
        exit(unreadable ? 1 : 0)
    }
}

// `--socket-path` wins outright. Otherwise a **named** root serves on
// `<root>/daemon.sock`, and a run that named nothing keeps the historic
// `<home>/.glasspane/engine.sock` name — renaming the socket of an existing
// installation is not this change's to make, and `StateRoot` is the one place
// the whole rule is written (the settings panel resolves through it too).
//
// The state root itself is resolved **below**, after the single-instance guard
// has decided that this run is the one that serves: nothing above this line may
// touch state, and neither may a run that is about to exit 65 (P8/R5-04's
// ordering half — see the comment on `stateRoot` where it is finally resolved).
let socketPath = StateRoot.engineSocketPath(
    explicitSocketPath: options.socketPath,
    stateRoot: options.stateDir
)
let log = EngineLog(quiet: !options.verbose)

// 单实例护栏（P1 v1.2 §11.1 + R2-02/A-18）：判定必须三态分开——「回了 hello」
// 「名字后面没有监听者（残留文件）」「有监听者但不开口」。旧实现用 helloSummary，
// 把后两种连同「3s 没回音」一起当成"没有 daemon"，随后无条件 unlink+bind，负载下
// 直接覆盖一个只是暂时没回话的活实例，留下没人连得上的孤儿；TCC 席位按进程身份
// 记账，用户在系统设置里看到的条目与真正服务请求的实例就可能对不上。
// `--force-socket` 才是显式抢占，`--socket-path` 起并行实例（不同 socket 即不同主体）。
//
// R5-07：护栏**必须在 `blockShutdownSignalsEarly()` 之前**跑完。旧顺序是先装遮罩再
// 护栏、而 sigwait 线程要到 `startShutdownWaiter` 才存在——那段窗口里 SIGTERM/SIGINT
// 被屏蔽却无人消费，配上无界的 DaemonProbe 读环就成了不可杀的启动。此刻信号还是
// 默认处置，Ctrl-C / kill 立刻生效；探测本身也已换成绝对时限 + 字节上限的有界会话。
let socketProbe = DaemonProbe()
let engineLiveness = socketProbe.liveness(socketPath: socketPath)
switch DaemonProbe.takeoverDecision(engineLiveness, force: options.forceSocket) {
case .refuse(let incumbent):
    let message = """
    glasspaned: \(socketPath) is already owned (\(incumbent)).
      - attach to that instance instead of starting a second one, or
      - use --socket-path <other> for a parallel instance, or
      - use --force-socket to take this name over (the old instance keeps running but loses the socket).
    """
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(65)
case .preempt(let incumbent):
    log.error("--force-socket: taking \(socketPath) over from \(incumbent); the previous instance keeps running but loses the socket")
case .bind:
    if case .noListener(let reason) = engineLiveness {
        // X-24: "no listener" is a statement about **listeners**, not a
        // permission to delete what is here. A regular file answers connect with
        // ECONNREFUSED/ENOTSOCK, so `--socket-path ~/.ssh/id_rsa` used to reach
        // this branch, print "binding it", unlink the private key and bind a
        // socket in its place. `SocketServer` now refuses that takeover in front
        // of every unlink; saying "nothing listens — binding it" here would be
        // announcing a plan this run is about to refuse, so the two statements
        // are split by what the inode actually is.
        if !DaemonProbe.nameIsClearableSocketName(socketPath) {
            // Not through EngineLog: quiet mode swallows it, and a run that is
            // about to exit having said nothing is the shape A-18 removed for
            // the probe listener. The sentence is the same one `SocketServer`
            // throws on its refusal path, so the pre-bind statement and the
            // bind-time refusal cannot describe the inode differently.
            FileHandle.standardError.write(Data(("""
            glasspaned: refusing to take over \(socketPath).
              \(DaemonProbe.nonSocketNameDescription(socketPath))
              Nothing was unlinked and this run will not bind here.
            """ + "\n").utf8))
        } else {
            log.info("nothing listens on \(socketPath) (\(reason)) — binding it")
        }
    }
}

// One resolution for the whole daemon: the sockets below and every state object
// handed to EngineCore come from this root, so a `--state-dir` run cannot serve
// from the sandbox while archiving into the per-user folder (or the other way
// round, which is how the real projects.json was lost).
//
// It sits **after** the single-instance guard on purpose (P8). The guard is what
// decides whether this process is the service; a second instance that is about
// to exit 65 owns nothing and gets to change nothing, and until this line moved
// it had already rewritten the *living* instance's state root — the sweep below
// chmods the root, its archive directory and every entry inside them. Tightening
// another process's state from a run that immediately loses the name is the same
// family of defect this round keeps finding: a check that speaks and then acts
// anyway. The ordering also puts the `--state-dir was not given` notice (written
// by `resolvedStateRoot`) in the only run that really is about to read and write
// that root, instead of in one that touches nothing.
let stateRoot = resolvedStateRoot(injected: options.stateDir)
let probeSocketPath = options.probeSocketPath ?? stateRoot.probeSocketFile
// R5-04: this process writes the archive, the registry and the approval chain,
// so it is the process that closes the exposure the umask left there — files and
// directories that predate the 0700/0600 rule are tightened once, here, and
// every path it could not tighten is named in the log. The one-shot maintenance
// subcommands deliberately do **not** do this: `--evidence-stats` and
// `--active-project` are the read-only probes the smoke gates use to measure
// which state root a run resolved, and a probe that chmods is not read-only.
stateRoot.tightenPermissions(log: log)

// A-18：engine.sock 有 §11.1 护栏，probe.sock 过去**一个都没有**——第二个 daemon
// 静默 unlink+bind 抢走探针名字，旧实例继续服务 engine.sock，归因面就此裂到两个进程
// 上（探针事件进 B、操作与证据记在 A）。探针监听者按协议永不回 hello，所以"连接能不
// 能建立"才是它的存活判据（waitForHello: false，不白等 3s）。默认行为不变：名字有主
// 就少开一个监听者并如实报降级，而不是抢；抢占要显式 --force-probe-socket。
// 判定必须在遮罩之前（同上），真正 start() 在遮罩之后——accept 线程要继承遮罩。
var probeListenerAllowed = options.probeEnabled
if options.probeEnabled {
    let probeLiveness = socketProbe.liveness(socketPath: probeSocketPath, waitForHello: false)
    switch DaemonProbe.takeoverDecision(probeLiveness, force: options.forceProbeSocket) {
    case .refuse(let incumbent):
        probeListenerAllowed = false
        // 不经 EngineLog（quiet 模式会被吞）：静默少一个监听者正是 A-18 要消灭的形状。
        FileHandle.standardError.write(Data(("""
        glasspaned: probe name \(probeSocketPath) is already owned (\(incumbent)).
          Starting WITHOUT a probe listener: Z5 black-box only, handlerProbe/stateDiff stay null.
          - use --force-probe-socket to take the name over, or
          - use --probe-socket-path <other> for this instance's own listener.
        """ + "\n").utf8))
    case .preempt(let incumbent):
        log.error("--force-probe-socket: taking \(probeSocketPath) over from \(incumbent); the previous listener keeps its engine.sock but loses the probe stream.")
    case .bind:
        break
    }
}
// 遮罩点必须早于本文件后续创建的任何线程（C33 runloop、probe accept、per-client、
// GCD worker）——线程继承创建者的信号遮罩，这是 sigwait 送达确定性的前提。
// 它也必须晚于上面两条护栏（见上），否则屏蔽期内无人消费信号 = 不可杀。
blockShutdownSignalsEarly()
// R6-07: the consumer thread has to exist **before** anything that can take time.
// It used to be started on the last line of startup — after the probe listener, the
// input monitor and `EngineCore` were wired — on the theory that "the mask is on and
// every thread-creating init is done". That left a window in which a masked signal had
// no consumer at all, and the signal gate kept hitting it: measured on this machine at
// 13× its core count, the stretch between the mask and the waiter overran the smoke's
// 6 s budget, so `SIGINT` sat pending with nothing scheduled to take it and the daemon
// read as unkillable. That is the shape R5-07 removed for the single-instance guard,
// reappearing one function later. Starting the thread first costs nothing: the
// registry is empty until a listener really binds, so an early exit unlinks nothing.
//
// S1-2（每日 2026-10-30）：读的那一个核心从前是下面那一句裸的 `var daemonCore: EngineCore?`。
// 盒子（`DaemonCoreHolder`）住在库里、读写共用一把 `NSLock`，所以**这段窗口里到达的 SIGTERM**
// 读到的是"还没接好"（nil），而不是一个正在被主线程写的非原子 Optional。声明挪到消费线程之前，
// 是为了让闭包读到的永远是同一个已初始化的引用；启动顺序一条没动。
let daemonCore = DaemonCoreHolder()
startShutdownWaiter(registry: shutdownSockets, inFlightAct: { daemonCore.inFlightOperationId() })
let channel = AXChannel()
// T9 progressive degradation is on by default: it needs no TCC permission
// (proc_pidinfo is same-user process inspection). C33 is injected by default
// since 2026-09-19 (P4 §36): the CGEvent tap creation itself is the honest
// permission probe — denied TCC means tapCreate fails and we degrade to the
// pure operation-right mutex form documented in P2 spec v2.0 §17.2.
// --no-c33 opts out explicitly (act never waits on user input).
var attributionGuard: AttributionGuard?
// A-08: whichever branch leaves the guard out has to say why, because the
// engine records "contamination not measured" from that statement — an
// unexplained absence would go back to reading as a clean window.
var inputMonitorAbsenceReason: String?
if options.c33Enabled {
    let inputMonitor = CGEventInputMonitor()
    if inputMonitor.startOnBackgroundRunLoop() {
        attributionGuard = AttributionGuard(inputSource: inputMonitor)
        log.info("C33 active: CGEvent input tap installed (AttributionGuard injected)")
    } else {
        inputMonitorAbsenceReason = "the CGEvent input tap could not be created by this daemon (Input Monitoring TCC not granted?)"
        log.info("C33 degraded: input tap unavailable (Input Monitoring TCC not granted?) — contamination undecidable, operation-right mutex only")
    }
} else {
    inputMonitorAbsenceReason = "C33 was declined at startup by the --no-c33 flag"
    log.info("C33 disabled via --no-c33 (pure no-guard form)")
}
// R3-1: the declaration is a statement about the machine, so it has to be
// observable in the run that made it — an agent reading the daemon's own output
// can then tell a declared-unattended run from one that merely never monitored.
if options.unattendedWindowDeclared {
    log.info("unattended window declared (contamination verdicts for unwatched windows are declarations, not measurements)")
} else if attributionGuard == nil {
    log.info("no unattended declaration and no input monitor: every window will read contaminated=true / attribution=weak")
}
// P6 spec v6.0 §5: the probe listener is on by default and self-degrades —
// without probe.sock nothing connects, so every act keeps the Z5 black-box
// form (handlerProbe/stateDiff null). --no-probe skips the listener entirely.
var probeInbox: ProbeInbox?
var probeServer: ProbeSocketServer?
// 收尾 waiter 唯一要问的那一个读数（本次实例有没有一份 act 正握着操作权）住在
// `daemonCore`——它已在遮罩点之后、消费线程创建之前声明（见上面 R6-07 + S1-2 那段），
// 核心在这一行之后才建出来，写的那一次走 `daemonCore.store(...)`。
if options.probeEnabled, probeListenerAllowed {
    let inbox = ProbeInbox()
    let server = ProbeSocketServer(
        socketPath: probeSocketPath,
        inbox: inbox,
        log: log,
        preemptsExistingSocket: options.forceProbeSocket
    )
    do {
        try server.start()
        probeInbox = inbox
        probeServer = server
        // Bound successfully, so this name is ours to remove on shutdown.
        shutdownSockets.register(probeSocketPath)
    } catch {
        // start() 自带同一套 bind→三态判定→只清无主名字的纪律（A-18），护栏到这里
        // 之间若被别的实例抢了名字，它会拒绝并如实抛 nameOccupied；其余是
        // bind/chmod/listen 一类 errno。降级口径不变：Z5 黑箱继续。
        // 与上面护栏同一诚实口径：不经 EngineLog（quiet 会把"少一个监听者"整个
        // 吞掉，而那正是 A-18 要消灭的形状）。
        log.error("probe socket unavailable (\(error)) — continuing Z5-only, signals stay null")
        FileHandle.standardError.write(Data(
            "glasspaned: probe socket unavailable (\(error)) — this instance stays Z5-only; handlerProbe/stateDiff stay null\n".utf8
        ))
    }
} else {
    log.info("probe listener disabled via --no-probe (Z5 black-box only)")
}
let core = EngineCore(
    channel: channel,
    // C-02/C-03 named both locations out loud instead of letting an omitted
    // argument decide; X-22 made that one argument: all three come from the
    // `stateRoot` resolved above, which is either the directory `--state-dir`
    // named or, with a line on stderr saying so, this process's per-user folder.
    projectRegistry: ProjectRegistry(stateRoot: stateRoot),
    evidenceStore: EvidenceStore.at(stateRoot: stateRoot),
    attributionGuard: attributionGuard,
    degradationTracker: DegradationTracker(),
    metricsProbe: ProcessMetricsProbe(),
    approvalGate: ApprovalGate(stateRoot: stateRoot, log: log),
    probeInbox: probeInbox,
    permissionsReport: { permissionProbes.snapshot() },
    inputMonitorAbsenceReason: inputMonitorAbsenceReason,
    declaresUnattendedWindow: options.unattendedWindowDeclared
)
daemonCore.store(core)
// X-22's read side: the root resolved above is the fact the console and the HTTP
// gateway both need, and until now it lived only in this process's argv.
core.stateRootPath = stateRoot.path
let dispatcher = Dispatcher(core: core, log: log)
let server = SocketServer(
    socketPath: socketPath,
    dispatcher: dispatcher,
    log: log,
    preemptsExistingSocket: options.forceSocket
)
// 消费线程已在遮罩之后立刻创建（见上面的 R6-07）；这里只登记 engine 自己的名字，
// 而且登记的时机由 `SocketServer` 在 bind 成功之后回调决定——在 `run()` 之前登记会
// 给"抢名失败的那一方去 unlink 现任的 socket"留出窗口，而那正是 A-18 三条状态判定要
// 消灭的形状。
//
// "listening on" 那一句同一个回调负责。它此前打在 `run()` **之前**，于是有一次
// `--force-socket` 指向一个普通文件的运行（实测）：stdout 先说
// `glasspaned 1.12.0 listening on /…/daemon.sock`，stderr 随后说"这个我不删、也不会绑"，
// 退出码 1，那个名字上没有任何服务（connect 回 ECONNREFUSED）。读 stdout 的人——脚本、
// 面板、以及本仓自己的冒烟脚本，它就是从那一句里取 socket 路径的——拿到的是一个从未成立的事实。
// 同一句"先宣布再测量"的形状本仓已经修过三轮，这次轮到最外层这一句。
server.onBound = {
    shutdownSockets.register(server.socketPath)
    FileHandle.standardOutput.write(
        Data("glasspaned \(core.version) listening on \(socketPath)\n".utf8)
    )
}

do {
    try server.run()
    probeServer?.stop()
    exit(0)
} catch {
    log.error("fatal: \(error)")
    probeServer?.stop()
    server.cleanup()
    exit(1)
}
