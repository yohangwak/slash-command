import Foundation

/// Reads Orca's runtime `worktree.ps` result to find the single active local workspace.
/// Returns `nil` (fail-closed) if the list is truncated, malformed, has zero or multiple active entries,
/// or points to a non-local execution host.
public enum OrcaAuthority {
    public static func activeWorkspace(ps payload: [String: Any]) -> String? {
        guard payload["truncated"] as? Bool == false,
              let worktrees = payload["worktrees"] as? [[String: Any]] else { return nil }
        let active = worktrees.filter { $0["isActive"] as? Bool == true }
        guard active.count == 1,
              active[0]["hostId"] as? String == "local",
              let worktreeID = active[0]["worktreeId"] as? String,
              !worktreeID.isEmpty else { return nil }
        return worktreeID
    }
}
