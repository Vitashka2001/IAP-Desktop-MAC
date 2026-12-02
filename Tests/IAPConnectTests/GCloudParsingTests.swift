import Foundation
import Testing
@testable import IAPConnect

@Suite("Розбір відповідей gcloud")
struct GCloudParsingTests {
    @Test func decodesInstances() throws {
        let json = """
        [
          {
            "id": "1234567890123456789",
            "name": "win-server-01",
            "zone": "https://www.googleapis.com/compute/v1/projects/demo/zones/europe-west3-c",
            "status": "RUNNING",
            "machineType": "https://www.googleapis.com/compute/v1/projects/demo/zones/europe-west3-c/machineTypes/e2-standard-4",
            "disks": [{
              "boot": true,
              "licenses": ["https://www.googleapis.com/compute/v1/projects/windows-cloud/global/licenses/windows-server-2022-dc"],
              "guestOsFeatures": [{"type": "WINDOWS"}, {"type": "MULTI_IP_SUBNET"}]
            }],
            "networkInterfaces": [{"networkIP": "10.0.0.5"}],
            "labels": {"env": "prod"}
          },
          {
            "id": 42,
            "name": "linux-box",
            "zone": "https://www.googleapis.com/compute/v1/projects/demo/zones/us-central1-a",
            "status": "TERMINATED",
            "disks": [{"boot": true, "licenses": ["https://www.googleapis.com/compute/v1/projects/debian-cloud/global/licenses/debian-12-bookworm"]}]
          }
        ]
        """
        let instances = try JSONDecoder().decode([ComputeInstance].self, from: Data(json.utf8))
        #expect(instances.count == 2)

        let win = instances[0]
        #expect(win.name == "win-server-01")
        #expect(win.zone == "europe-west3-c")
        #expect(win.status == .running)
        #expect(win.machineType == "e2-standard-4")
        #expect(win.internalIP == "10.0.0.5")
        #expect(win.isWindows)
        #expect(win.osDescription == "Windows Server 2022 DC")
        #expect(win.key(project: "demo") == InstanceKey(project: "demo", zone: "europe-west3-c", name: "win-server-01"))

        let linux = instances[1]
        #expect(linux.id == "42")
        #expect(linux.status == .stopped)
        #expect(!linux.isWindows)
        #expect(linux.osDescription == "Debian 12 Bookworm")
        #expect(linux.internalIP == nil)
    }

    @Test func decodesAccountsAndProjects() throws {
        let accounts = try JSONDecoder().decode([GCloudAccount].self, from: Data("""
        [{"account": "a@example.com", "status": ""}, {"account": "b@example.com", "status": "ACTIVE"}]
        """.utf8))
        #expect(accounts.first(where: \.isActive)?.account == "b@example.com")

        let projects = try JSONDecoder().decode([GCloudProject].self, from: Data("""
        [{"projectId": "p-1", "name": "Finance", "projectNumber": "1"}, {"projectId": "p-2"}]
        """.utf8))
        #expect(projects[0].displayName == "Finance (p-1)")
        #expect(projects[1].displayName == "p-2")
    }

    @Test func instanceStatusMapping() {
        #expect(InstanceStatus(rawStatus: "RUNNING") == .running)
        #expect(InstanceStatus(rawStatus: "TERMINATED") == .stopped)
        #expect(InstanceStatus(rawStatus: "STAGING") == .transitioning)
        #expect(InstanceStatus(rawStatus: "weird") == .unknown)
    }

    @Test func errorParserExtractsErrorLines() {
        let stderr = """
        WARNING: something harmless
        ERROR: (gcloud.compute.instances.list) Some requests did not succeed:
         - Required 'compute.instances.list' permission for 'projects/demo'
        """
        #expect(GCloudErrorParser.message(from: stderr, exitCode: 1) == "Some requests did not succeed:")
    }

    @Test func errorParserRecognisesKnownProblems() {
        #expect(GCloudErrorParser.message(
            from: "ERROR: gcloud failed to load. You are running gcloud with Python 3.9, which is no longer supported by gcloud.",
            exitCode: 1
        ).contains("Python 3.10+"))
        #expect(GCloudErrorParser.message(
            from: "ERROR: (gcloud.compute.instances.list) You do not currently have an active account selected.",
            exitCode: 1
        ).contains("Увійти"))
    }

    @Test func errorParserFallsBackToTailOrCode() {
        #expect(GCloudErrorParser.message(from: "line1\nline2\n", exitCode: 2) == "line1\nline2")
        #expect(GCloudErrorParser.message(from: "", exitCode: 2) == "gcloud завершився з кодом 2")
    }

    @Test func tunnelArguments() {
        let args = GCloudClient.tunnelArguments(
            key: InstanceKey(project: "my-gcp-project", zone: "europe-west3-c", name: "win-server-01"),
            remotePort: 3389,
            localPort: 13389
        )
        #expect(args == [
            "compute", "start-iap-tunnel", "win-server-01", "3389",
            "--local-host-port=127.0.0.1:13389",
            "--zone", "europe-west3-c",
            "--project", "my-gcp-project",
        ])
    }
}
