import XCTest
import Foundation
@testable import SlashCommandCore

final class OrcaAuthorityTests: XCTestCase {
    private func parseJSON(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testReturnsSingleActiveLocalWorkspace() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false,
          "worktrees": [
            {"worktreeId": "a", "isActive": false, "hostId": "local"},
            {"worktreeId": "b", "isActive": true, "hostId": "local"}
          ]
        }
        """#)
        XCTAssertEqual(OrcaAuthority.activeWorkspace(ps: payload), "b")
    }

    func testReturnsNilWhenNoActiveWorkspace() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false,
          "worktrees": [
            {"worktreeId": "a", "isActive": false, "hostId": "local"},
            {"worktreeId": "b", "isActive": false, "hostId": "local"}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenTwoActiveWorkspaces() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false,
          "worktrees": [
            {"worktreeId": "a", "isActive": true, "hostId": "local"},
            {"worktreeId": "b", "isActive": true, "hostId": "local"}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenActiveWorkspaceHasRemoteHost() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false,
          "worktrees": [
            {"worktreeId": "b", "isActive": true, "hostId": "runtime:env1"}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenHostIDIsMissing() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false,
          "worktrees": [
            {"worktreeId": "b", "isActive": true}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenTruncatedIsTrue() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": true,
          "worktrees": [
            {"worktreeId": "b", "isActive": true, "hostId": "local"}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenTruncatedKeyIsMissing() throws {
        let payload = try parseJSON(#"""
        {
          "worktrees": [
            {"worktreeId": "b", "isActive": true, "hostId": "local"}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenWorktreesKeyIsMissing() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenIsActiveIsStringTrue() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false,
          "worktrees": [
            {"worktreeId": "b", "isActive": "true", "hostId": "local"}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }

    func testReturnsNilWhenWorktreeIDIsEmpty() throws {
        let payload = try parseJSON(#"""
        {
          "truncated": false,
          "worktrees": [
            {"worktreeId": "", "isActive": true, "hostId": "local"}
          ]
        }
        """#)
        XCTAssertNil(OrcaAuthority.activeWorkspace(ps: payload))
    }
}
