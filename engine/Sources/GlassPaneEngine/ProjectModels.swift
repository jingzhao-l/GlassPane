import Foundation

// MARK: - Project Entry (P1 spec v1.4 §1.1)

/// A registered project in the GlassPane project registry.
public struct ProjectEntry: Codable, Equatable {
    public static let maxDisplayNameLength = 256
    /// 与 `attach` 读侧（`Dispatcher.handleAttach` 的 `ParamValidation.optString(...,
    /// maxLength: 512)`）和壳写盘侧（`mcp-shell/src/project-registry.ts` 的
    /// `BUNDLE_ID_MAX_LENGTH`）同一个界。这一份是写盘侧的第二道闸：没有它，
    /// `gp_project_set` 能把一个 `attach` 永远拒收的 bundleId 存进 projects.json
    /// （壳那侧的 512 若被放宽，没有任何 daemon 对照闸会红）——正是 tools.ts 自己
    /// 记过的"attachable and permanently unregisterable"形状在写侧的镜像。
    public static let maxBundleIdLength = 512
    public static let maxProjects = 128

    public let projectId: String
    public var displayName: String
    public var bundleId: String?
    public var pid: Int32?
    public var recipeConfigPath: String?
    public var calibrationAssetsPath: String?
    public var evidenceStoragePath: String?
    public var createdAt: String

    public init(
        projectId: String,
        displayName: String,
        bundleId: String? = nil,
        pid: Int32? = nil,
        recipeConfigPath: String? = nil,
        calibrationAssetsPath: String? = nil,
        evidenceStoragePath: String? = nil,
        createdAt: String
    ) {
        self.projectId = projectId
        self.displayName = displayName
        self.bundleId = bundleId
        self.pid = pid
        self.recipeConfigPath = recipeConfigPath
        self.calibrationAssetsPath = calibrationAssetsPath
        self.evidenceStoragePath = evidenceStoragePath
        self.createdAt = createdAt
    }
}
