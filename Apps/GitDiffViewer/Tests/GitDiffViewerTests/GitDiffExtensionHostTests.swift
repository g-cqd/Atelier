import DiffComparison
import Foundation
import Testing

@testable import GitDiffViewerUI

@MainActor
@Suite("GitDiffViewerUI · Sunset Extension State Round-Trip")
struct GitDiffExtensionHostTests {
    @Test("Repository state round-trips with default HEAD, explicit refs, directory alias, and fallback directory")
    func repositoryRoundTrip() {
        let withRefs = GitDiffEmbeddedPaneView.configuration(
            from: ["repo": "/tmp/demo", "leftRef": "main", "rightRef": "feat/ext"],
            fallbackDirectory: "/tmp/ignored"
        )
        #expect(
            withRefs
                == .repository(
                    URL(filePath: "/tmp/demo", directoryHint: .isDirectory),
                    leftRef: "main",
                    rightRef: "feat/ext"
                )
        )
        if let withRefs {
            #expect(
                GitDiffEmbeddedPaneView.encodeState(withRefs)
                    == ["repo": "/tmp/demo", "leftRef": "main", "rightRef": "feat/ext"]
            )
        }

        let fromDirAlias = GitDiffEmbeddedPaneView.configuration(
            from: ["directory": "/tmp/alias"],
            fallbackDirectory: nil
        )
        #expect(
            fromDirAlias
                == .repository(URL(filePath: "/tmp/alias", directoryHint: .isDirectory), leftRef: "HEAD", rightRef: nil)
        )

        let fromFallback = GitDiffEmbeddedPaneView.configuration(from: [:], fallbackDirectory: "/tmp/cwd")
        #expect(
            fromFallback
                == .repository(URL(filePath: "/tmp/cwd", directoryHint: .isDirectory), leftRef: "HEAD", rightRef: nil)
        )

        #expect(GitDiffEmbeddedPaneView.configuration(from: [:], fallbackDirectory: nil) == nil)
    }

    @Test("Patch and file-pair states round-trip accurately")
    func patchAndFilesRoundTrip() {
        let patchCfg = GitDiffEmbeddedPaneView.configuration(
            from: ["patch": "/tmp/fix.patch"],
            fallbackDirectory: "/tmp/cwd"
        )
        #expect(patchCfg == .patch(URL(filePath: "/tmp/fix.patch")))
        if let patchCfg {
            #expect(GitDiffEmbeddedPaneView.encodeState(patchCfg) == ["patch": "/tmp/fix.patch"])
        }

        let filesCfg = GitDiffEmbeddedPaneView.configuration(
            from: ["left": "/tmp/a.swift", "right": "/tmp/b.swift"],
            fallbackDirectory: nil
        )
        #expect(filesCfg == .files(left: URL(filePath: "/tmp/a.swift"), right: URL(filePath: "/tmp/b.swift")))
        if let filesCfg {
            #expect(GitDiffEmbeddedPaneView.encodeState(filesCfg) == ["left": "/tmp/a.swift", "right": "/tmp/b.swift"])
        }
    }
}
