import Testing
@testable import NearpaneHost

struct InstallationLocationTests {
    @Test func readOnlyImageAndTranslocation() {
        #expect(InstallationLocation.requiresCopy(path: "/Volumes/Nearpane/Nearpane.app", readOnly: true))
        #expect(InstallationLocation.requiresCopy(path: "/private/var/folders/ab/xyz/T/AppTranslocation/id/d/Nearpane.app", readOnly: nil))
    }

    @Test func neverBlockOrdinaryExternalOrManagedCopies() {
        #expect(!InstallationLocation.requiresCopy(path: "/Volumes/Work/Nearpane.app", readOnly: false))
        #expect(!InstallationLocation.requiresCopy(path: "/Volumes/Work/Nearpane.app", readOnly: nil))
        #expect(!InstallationLocation.requiresCopy(path: "/Applications/Nearpane.app", readOnly: true))
        #expect(!InstallationLocation.requiresCopy(path: "/Users/person/AppTranslocation/Nearpane.app", readOnly: false))
    }
}
