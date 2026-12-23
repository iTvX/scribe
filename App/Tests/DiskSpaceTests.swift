import Foundation
import Testing

@Suite struct DiskSpaceTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "scribe-disk-\(UUID().uuidString)")

    private func space(reported: Int64?, really: Int64) -> DiskSpace {
        DiskSpace(reported: { _ in reported }, canAllocate: { bytes, _ in bytes <= really })
    }

    @Test func plentyOfSpaceNeedsNoFile() {
        let space = DiskSpace(reported: { _ in DiskSpace.plenty }, canAllocate: { _, _ in Issue.record("probed"); return false })
        for need in DiskSpace.Need.allCases {
            #expect(space.hasRoom(for: need, in: directory))
        }
    }

    /// The reported number only says when to look closer: a full APFS volume
    /// still reports some, and purgeable space is not in it.
    @Test func withLittleSpaceTheDiskDecides() {
        for reported in [nil, -5, 0, 33_000_000, DiskSpace.plenty - 1] as [Int64?] {
            #expect(space(reported: reported, really: .max).hasRoom(for: .deploy, in: directory))
            #expect(space(reported: reported, really: 60_000_000).hasRoom(for: .run, in: directory))
            #expect(!space(reported: reported, really: 60_000_000).hasRoom(for: .deploy, in: directory))
            #expect(!space(reported: reported, really: 1_000_000).hasRoom(for: .run, in: directory))
        }
    }

    @Test func aFolderThatCannotBeCheckedHasRoom() throws {
        #expect(DiskSpace.reportedFree(in: directory) == nil)
        #expect(DiskSpace().hasRoom(for: .deploy, in: directory))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        #expect(DiskSpace.canAllocate(1_000, in: directory))
        // Something in the way of the check's own file.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try FileManager.default.createDirectory(at: directory.appending(path: ".scribe-space-check"), withIntermediateDirectories: false)
        #expect(DiskSpace.canAllocate(1_000, in: directory))
    }

    /// More than any disk has is refused, which is what a full one does.
    /// librime redeploys when the folder looks changed, so it must not.
    @Test func theCheckLeavesNoTrace() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: directory.path)
        #expect(try #require(DiskSpace.reportedFree(in: directory)) > 0)
        #expect(DiskSpace.canAllocate(1_000_000, in: directory))
        #expect(!DiskSpace.canAllocate(1 << 50, in: directory))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        #expect(try FileManager.default.attributesOfItem(atPath: directory.path)[.modificationDate] as? Date == old)
    }
}

@Suite struct BuildFolderTests {
    @Test func onlyEmptyBinariesDirectlyInTheFolderGo() throws {
        let fileManager = FileManager.default
        let user = fileManager.temporaryDirectory.appending(path: "scribe-build-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: user) }
        #expect(BuildFolder.removeEmptyBinaries(in: user) == [])
        let build = user.appending(path: "build")
        try fileManager.createDirectory(at: build.appending(path: "folder.bin"), withIntermediateDirectories: true)
        let elsewhere = user.appending(path: "elsewhere.bin")
        for file in [build.appending(path: "b.table.bin"), build.appending(path: "a.prism.bin"), build.appending(path: "a.schema.yaml"),
                     build.appending(path: "folder.bin/inner.bin"), user.appending(path: "mine.bin"), elsewhere] {
            try Data().write(to: file)
        }
        try Data("x".utf8).write(to: build.appending(path: "full.bin"))
        try fileManager.createSymbolicLink(at: build.appending(path: "link.bin"), withDestinationURL: elsewhere)

        #expect(BuildFolder.removeEmptyBinaries(in: user) == ["a.prism.bin", "b.table.bin"])
        #expect(try Set(fileManager.contentsOfDirectory(atPath: build.path)) == ["a.schema.yaml", "folder.bin", "full.bin", "link.bin"])
        #expect(try fileManager.contentsOfDirectory(atPath: build.appending(path: "folder.bin").path) == ["inner.bin"])
        #expect(fileManager.fileExists(atPath: user.appending(path: "mine.bin").path))
        #expect(fileManager.fileExists(atPath: elsewhere.path))
    }

    @Test func aBuildFolderThatIsALinkIsLeftAlone() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "scribe-build-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: root) }
        let other = root.appending(path: "other")
        let user = root.appending(path: "user")
        try fileManager.createDirectory(at: other, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        try Data().write(to: other.appending(path: "a.bin"))
        try fileManager.createSymbolicLink(at: user.appending(path: "build"), withDestinationURL: other)
        #expect(BuildFolder.removeEmptyBinaries(in: user) == [])
        #expect(fileManager.fileExists(atPath: other.appending(path: "a.bin").path))
    }
}
