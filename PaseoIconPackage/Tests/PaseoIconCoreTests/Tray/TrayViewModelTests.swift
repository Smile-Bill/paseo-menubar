import Foundation
import Testing
@testable import PaseoIconCore

struct TrayViewModelTests {
    private func build(_ hosts: [HostSnapshot], configError: String? = nil) -> TrayViewModel {
        TrayViewModelBuilder.build(hosts: hosts, configError: configError)
    }

    // The second host reports a newer completion after the first host fills
    // the row cap. Activity and agent metadata timestamps do not affect Done
    // ordering, and old daemons' undated rows follow dated completions.
    @Test("sorts done by daemon completion across hosts before capping")
    func doneCompletionOrder() throws {
        let undated = (0..<14).map { Fixture.workspace("undated-\($0)") }
        let older = Fixture.workspace("older", activityAt: "2026-12-20T00:00:00Z",
                                      statusEnteredAt: "2026-12-11T08:00:00Z")
        let recent = Fixture.workspace("recent", statusEnteredAt: "2026-12-11T08:00:00.123Z")
        let latest = try JSONDecoder().decode(WorkspaceDescriptor.self, from: Data("""
        {"id":"latest","projectId":"p1","projectDisplayName":"Paseo","name":"Latest",
         "status":"done","statusEnteredAt":"2026-12-11T03:01:00-05:00"}
        """.utf8))
        let invalid = [
            Fixture.workspace("invalid", statusEnteredAt: "unknown"),
            Fixture.workspace("trailing-junk", statusEnteredAt: "2026-12-21T08:00:00Zgarbage"),
            Fixture.workspace("impossible-date", statusEnteredAt: "2027-02-31T00:00:00Z"),
            Fixture.workspace("short-hour", statusEnteredAt: "2026-12-21T8:00:00Z"),
            Fixture.workspace("named-zone", statusEnteredAt: "2026-12-21T08:00:00GMT"),
        ]
        let model = build([
            Fixture.host(undated + [older], agents: [
                Fixture.agent("older", workspaceId: "older", updatedAt: "2026-12-21T00:00:00Z"),
            ]),
            Fixture.host([recent, latest] + invalid, hostId: "other"),
        ])

        let done = try #require(model.sections.first)
        #expect(done.rows.map(\.workspaceId) == ["latest", "recent", "older"] + undated.prefix(12).map(\.id))
        #expect(done.overflow == 7)
    }

    // Two agents share one workspace. The counters follow agent lifecycle and unread
    // flags individually, and neither an archived agent nor an offline host is counted.
    @Test("counts sessions separately within a workspace")
    func sessionCounts() {
        let workspace = Fixture.workspace("w1", status: "running")
        let running = Fixture.agent("a", status: "running")
        let second = Fixture.agent("b", status: "running")
        let finished = Fixture.agent("b", requiresAttention: true, attentionReason: "finished")
        let acknowledged = Fixture.agent("b", requiresAttention: false, attentionReason: "finished")
        let archived = Fixture.agent("old", status: "running", archivedAt: "2026-08-16T00:00:00Z")
        let offline = Fixture.host(hostId: "offline", status: .disconnected, agents: [running])

        let initially = build([Fixture.host([workspace], agents: [running, second, archived]), offline])
        #expect(initially.runningSessions.map(\.title) == ["a", "b"])
        #expect(initially.needsYouCount == 0)
        #expect(initially.sessionCountsIncomplete)

        let completed = build([Fixture.host([workspace], agents: [running, finished])])
        #expect(completed.runningSessions.map(\.target.agentId) == ["a"])
        #expect(completed.needsYouCount == 1)
        #expect(completed.needsYou.first?.kind == .finished)
        #expect(!completed.sessionCountsIncomplete)

        let read = build([Fixture.host([workspace], agents: [running, acknowledged])])
        #expect(read.needsYouCount == 0)
    }

    @Test("shows the Paseo mark when there are no workspaces at all")
    func emptyFleet() {
        let model = build([Fixture.host()])
        #expect(model.icon == .done)
        #expect(model.count == 0)
    }

    @Test("shows the done icon when everything is done, because done is the resting state")
    func allDone() {
        let model = build([Fixture.host([Fixture.workspace("w1"), Fixture.workspace("w2")])])
        #expect(model.icon == .done)
        #expect(model.count == 0)
        #expect(model.sections.map(\.bucket) == [.done])
    }

    @Test("shows the running icon when a workspace is running and nothing outranks it")
    func running() {
        let model = build([Fixture.host([Fixture.workspace("w1", status: "running")])])
        #expect(model.icon == .running)
        #expect(model.count == 0)
    }

    @Test("lets a counted bucket outrank running")
    func attentionOutranksRunning() {
        let model = build([Fixture.host([
            Fixture.workspace("w1", status: "running"),
            Fixture.workspace("w2", status: "attention"),
        ])])
        #expect(model.icon == .attention)
        #expect(model.count == 1)
    }

    @Test("counts needs_input, failed, and attention but never done or running")
    func countedBuckets() {
        let model = build([Fixture.host([
            Fixture.workspace("a", status: "needs_input"),
            Fixture.workspace("b", status: "failed"),
            Fixture.workspace("c", status: "attention"),
            Fixture.workspace("d", status: "running"),
            Fixture.workspace("e", status: "done"),
        ])])
        #expect(model.count == 3)
        #expect(model.icon == .needsInput)
    }

    @Test("picks the icon of the highest-priority non-empty bucket in section order")
    func iconFollowsSectionOrder() {
        // failed, running, and done are all present; only failed outranks the
        // others in section order, so only the ordering rule can produce this.
        let model = build([Fixture.host([
            Fixture.workspace("a", status: "done"),
            Fixture.workspace("b", status: "running"),
            Fixture.workspace("c", status: "failed"),
        ])])
        #expect(model.icon == .failed)
    }

    @Test("asks for a red icon exactly when a workspace needs the user")
    func needsAttention() {
        // The three counted buckets each raise it on their own, and the two
        // resting ones never do — a workspace that is merely working is not a
        // reason to paint the menu bar red.
        for status in ["needs_input", "failed", "attention"] {
            let model = build([Fixture.host([Fixture.workspace("w1", status: status)])])
            #expect(model.needsAttention, "\(status) should need attention")
        }
        for status in ["running", "done"] {
            let model = build([Fixture.host([Fixture.workspace("w1", status: status)])])
            #expect(!model.needsAttention, "\(status) should not need attention")
        }
        #expect(!build([Fixture.host()]).needsAttention)
        #expect(!TrayViewModel.empty.needsAttention)
    }

    @Test("paints the icon with the bucket of the most urgent needs-you kind")
    func iconFollowsNeedsYouRanking() throws {
        // The icon rule no longer walks the section order: it is the first
        // entry's kind mapped straight onto its bucket. A missing mapping
        // would drop the icon to `running` or `done` while the list still
        // asks for the user, so every kind must map.
        for kind in TrayNeedsYouKind.allCases {
            let bucket = try #require(TrayViewModelBuilder.iconBucket[kind])
            let workspace = Fixture.workspace(
                "w1",
                status: kind == .needsInput ? "needs_input" : kind == .failed ? "failed" : "attention"
            )
            #expect(build([Fixture.host([workspace])]).icon == bucket)
        }
    }

    @Test("does not ask for a red icon for a bucket this build does not know, or a host it cannot vouch for")
    func needsAttentionExclusions() {
        // The two cases where workspaces exist but the icon must stay calm:
        // an unknown state is exactly the thing this build cannot judge, and a
        // disconnected host's rows are data nothing can vouch for.
        #expect(!build([Fixture.host([Fixture.workspace("w1", status: "brand_new_bucket")])]).needsAttention)
        #expect(!build([Fixture.host([Fixture.workspace("w1", status: "needs_input")], status: .disconnected)]).needsAttention)
    }

    @Test("ranks the needs-you list by urgency and leaves Done the only section")
    func needsYouRanking() {
        // All five buckets, supplied in an order matching none of the ranking,
        // so every position is pinned. The three "needs you" states arrive
        // from the workspace buckets; the finished kind outranks nothing here
        // because a ranked list, not a section order, is what now decides.
        let model = build([Fixture.host([
            Fixture.workspace("e", status: "done"),
            Fixture.workspace("d", status: "running"),
            Fixture.workspace("c", status: "attention"),
            Fixture.workspace("b", status: "failed"),
            Fixture.workspace("a", status: "needs_input"),
        ])])
        #expect(model.needsYou.map(\.kind) == [.needsInput, .failed, .finished])
        #expect(model.needsYou.map(\.target.workspaceId) == ["a", "b", "c"])
        #expect(model.sections.map(\.bucket) == [.done])
        // The running workspace has no agent row to carry it, so it stands in
        // the running list under its own name.
        #expect(model.runningSessions.map(\.title) == ["d"])
        #expect(model.icon == .needsInput)
        #expect(model.count == 3)
    }

    @Test("leaves Done as the only workspace section")
    func onlyDoneSection() {
        let model = build([Fixture.host([
            Fixture.workspace("a", status: "needs_input"),
            Fixture.workspace("e", status: "done"),
        ])])
        #expect(model.sections.map(\.bucket) == [.done])
        #expect(model.needsYouCount == 1)
    }

    @Test("takes the bucket from the daemon rather than deriving one")
    func daemonOwnsTheBucket() {
        // The workspace's own agent is idle and wants nothing; the daemon
        // still says `needs_input`, and the daemon wins.
        let model = build([Fixture.host([Fixture.workspace("w1", status: "needs_input")], agents: [Fixture.agent("a1")])])
        #expect(model.needsYouCount == 1)
        #expect(model.needsYou.first?.kind == .needsInput)
        #expect(model.sections.isEmpty)
    }

    @Test("names a bucket this build has never heard of, rather than guessing or dropping it")
    func unknownBucket() {
        // The daemon is not version-pinned. A bucket it adds tomorrow must not
        // be sorted into one of these five, counted, or put on the icon — all
        // three would be the guess the rule forbids. It must also not vanish:
        // the spec's words are "renders as an unknown row", and three live
        // workspaces reading as an empty fleet is the silent cap in another
        // costume.
        let model = build([Fixture.host([
            Fixture.workspace("w1", status: "brand_new_bucket"),
            Fixture.workspace("w2", status: "needs_input"),
        ])])
        #expect(model.needsYouCount == 1)
        #expect(model.count == 1)
        #expect(model.unknownStates == ["brand_new_bucket": 1])
    }

    @Test("counts each unknown state separately, and keeps them off the icon")
    func unknownBucketsCounted() {
        let model = build([Fixture.host([
            Fixture.workspace("w1", status: "blocked"),
            Fixture.workspace("w2", status: "blocked"),
            Fixture.workspace("w3", status: "quarantined"),
        ])])
        #expect(model.unknownStates == ["blocked": 2, "quarantined": 1])
        #expect(model.sections.isEmpty)
        // Whether an unknown state needs attention is the one thing this build
        // cannot work out, so it reaches neither the glyph nor the badge.
        #expect(model.icon == .done)
        #expect(model.count == 0)
    }

    @Test("leaves an archived workspace out of the unknown count too")
    func unknownBucketArchiving() {
        // Archiving is checked before the bucket, so a row on its way out does
        // not turn into a complaint about an unknown state.
        let model = build([Fixture.host([
            Fixture.workspace("w1", status: "blocked", archivingAt: "2026-08-16T00:00:00.000Z"),
        ])])
        #expect(model.unknownStates.isEmpty)
    }

    @Test("excludes workspaces being archived from counts and rows")
    func excludesArchiving() {
        let model = build([Fixture.host([Fixture.workspace("w1", status: "needs_input", archivingAt: "2026-08-16T00:00:00.000Z")])])
        #expect(model.icon == .done)
        #expect(model.count == 0)
        #expect(model.sections.isEmpty)
    }

    @Test("excludes a disconnected host's workspaces from counts")
    func excludesDisconnected() {
        let model = build([Fixture.host([Fixture.workspace("w1", status: "needs_input")], status: .disconnected)])
        #expect(model.icon == .done)
        #expect(model.count == 0)
    }

    @Test("carries the workspace's own name and project, not a derived label")
    func rowContent() throws {
        let model = build([Fixture.host([Fixture.workspace("w1", name: "fix-login", projectDisplayName: "paseo-menubar")])])
        let row = try #require(model.sections.first?.rows.first)
        #expect(row.label == "fix-login")
        #expect(row.projectName == "paseo-menubar")
    }

    @Test("omits the host label with a single host and includes it with two")
    func hostLabelVisibility() {
        let single = build([Fixture.host([Fixture.workspace("w1")])])
        #expect(single.sections.first?.rows.first?.hostLabel == nil)

        let multiple = build([
            Fixture.host([Fixture.workspace("w1")]),
            Fixture.host(hostId: "h2", label: "studio", serverId: "srv-2"),
        ])
        #expect(multiple.sections.first?.rows.first?.hostLabel == "laptop")
    }

    @Test("caps section rows at 15 and reports the overflow, but never caps the needs-you count")
    func sectionCap() throws {
        let manyDone = (0..<18).map { Fixture.workspace("w\($0)") }
        let doneModel = build([Fixture.host(manyDone)])
        let section = try #require(doneModel.sections.first)
        #expect(section.rows.count == 15)
        #expect(section.overflow == 3)
        #expect(doneModel.count == 0)

        // The needs-you list is unbounded here; the panel shows the first
        // fifteen and names the remainder, so the count is the whole story.
        let manyNeeding = (0..<18).map { Fixture.workspace("w\($0)", status: "needs_input") }
        let needingModel = build([Fixture.host(manyNeeding)])
        #expect(needingModel.needsYouCount == 18)
        #expect(needingModel.count == 18)
    }

    @Test("names hosts whose workspace list was capped so the rows are never a silent subset")
    func truncatedHosts() {
        let model = build([
            Fixture.host([Fixture.workspace("w1")], workspacesTruncated: true),
            Fixture.host(hostId: "h2", label: "studio"),
        ])
        #expect(model.truncatedHosts == ["laptop"])
    }

    @Test("names hosts whose agent page was capped, because their click targets may be missing")
    func agentTruncatedHosts() {
        let model = build([
            Fixture.host([Fixture.workspace("w1")], agentsTruncated: true),
            Fixture.host(hostId: "h2", label: "studio"),
        ])
        #expect(model.agentIndexTruncatedHosts == ["laptop"])
        #expect(model.truncatedHosts.isEmpty)
    }

    @Test("ignores truncation on a host whose workspaces are excluded anyway")
    func truncationOnDisconnected() {
        let model = build([Fixture.host(
            [Fixture.workspace("w1")],
            status: .disconnected,
            workspacesTruncated: true,
            agentsTruncated: true
        )])
        #expect(model.truncatedHosts.isEmpty)
        #expect(model.agentIndexTruncatedHosts.isEmpty)
    }

    @Test("reports host connection state for the status footer")
    func hostStatuses() {
        let model = build([
            Fixture.host(status: .connected),
            Fixture.host(hostId: "h2", label: "studio", status: .disconnected, serverId: nil),
        ])
        #expect(model.hostStatuses == [
            TrayHostStatus(hostId: "h1", label: "laptop", status: .connected),
            TrayHostStatus(hostId: "h2", label: "studio", status: .disconnected),
        ])
    }

    @Test("carries a configuration error through to the menu, keeping the last good hosts")
    func configError() {
        let model = build([Fixture.host([Fixture.workspace("w1", status: "failed")])], configError: "registry error\n\nnot valid JSON")
        #expect(model.configError == "registry error\n\nnot valid JSON")
        #expect(model.count == 1)
    }

    @Test("has no configuration error by default")
    func noConfigError() {
        #expect(build([Fixture.host()]).configError == nil)
    }

    @Test("carries serverId on rows so a click can build a deep link")
    func rowServerId() throws {
        let row = try #require(build([Fixture.host([Fixture.workspace("w1")])]).sections.first?.rows.first)
        #expect(row.serverId == "srv-1")
        #expect(row.workspaceId == "w1")
    }
}

struct ResolveHostNameTests {
    /// Every case supplies a distinct value at every tier, so a wrong
    /// precedence picks a different string rather than one that coincides.
    private func tiers(label: String? = "explicit-label", hostname: String? = "live-hostname", serverId: String? = "srv-id") -> String {
        resolveHostName(label: label, hostname: hostname, serverId: serverId, endpointHint: "127.0.0.1:6767")
    }

    @Test("prefers the explicit label over everything else")
    func prefersLabel() {
        #expect(tiers() == "explicit-label")
    }

    @Test("falls through the tiers in order")
    func fallsThrough() {
        #expect(tiers(label: nil) == "live-hostname")
        #expect(tiers(label: nil, hostname: nil) == "srv-id")
        #expect(tiers(label: nil, hostname: nil, serverId: nil) == "127.0.0.1:6767")
    }

    @Test("pins an explicit label even once a hostname arrives")
    func labelWins() {
        #expect(tiers(label: "Local", hostname: "build-box.local") == "Local")
    }

    @Test("drops the mDNS suffix a machine announces itself with")
    func dropsSuffix() {
        func shorten(_ hostname: String) -> String { tiers(label: nil, hostname: hostname) }
        #expect(shorten("build-box.local") == "build-box")
        #expect(shorten("build-box.localdomain") == "build-box")
        #expect(shorten("AI-MBP.LOCAL") == "AI-MBP")
        // A fully-qualified name may carry the DNS root dot.
        #expect(shorten("build-box.local.") == "build-box")
    }

    @Test("strips the suffix only at the end, and only as a whole label")
    func stripsPrecisely() {
        func shorten(_ hostname: String) -> String { tiers(label: nil, hostname: hostname) }
        // Not a suffix: the machine is simply named this.
        #expect(shorten("mylocal") == "mylocal")
        // Not at the end: a real domain that happens to contain the word.
        #expect(shorten("box.local.example.com") == "box.local.example.com")
        // `.localdomain` must win over `.local`, or the result keeps a stray `domain`.
        #expect(shorten("box.localdomain") == "box")
    }

    @Test("falls through rather than rendering an empty name")
    func neverEmpty() {
        #expect(tiers(label: nil, hostname: ".local") == "srv-id")
        #expect(tiers(label: nil, hostname: "") == "srv-id")
    }

    @Test("shortens the label the same way it shortens the hostname")
    func labelShortened() {
        // The label comes from the Paseo desktop app's profile, whose default
        // is the machine's mDNS name, so it carries the same suffix and gets
        // the same treatment.
        #expect(tiers(label: "foo.local") == "foo")
        #expect(tiers(label: "foo.localdomain") == "foo")
        #expect(tiers(label: "FOO.LOCAL") == "FOO")
        // Still only at the end, and still only as a whole label.
        #expect(tiers(label: "mylocal") == "mylocal")
        #expect(tiers(label: "box.local.example.com") == "box.local.example.com")
    }

    @Test("falls through rather than rendering a label that is nothing but a suffix")
    func labelNeverEmpty() {
        #expect(tiers(label: ".local") == "live-hostname")
    }

    @Test("leaves the endpoint alone, because it is an address and not a name")
    func endpointVerbatim() {
        // The last resort names what the tray dials. Trimming it would show a
        // string that is not the address, and IPv6 literals and ports live here.
        #expect(resolveHostName(label: nil, hostname: nil, serverId: nil, endpointHint: "build-box.local:6767") == "build-box.local:6767")
    }
}

struct TrayViewModelHostNamingTests {
    @Test("shows the live hostname in the host status line when the entry has no label")
    func liveHostname() {
        let model = TrayViewModelBuilder.build(hosts: [Fixture.host(label: nil, hostname: "build-box.local", serverId: "srv_example")])
        #expect(model.hostStatuses == [TrayHostStatus(hostId: "h1", label: "build-box", status: .connected)])
    }

    @Test("falls back to the serverId when the daemon reports no hostname")
    func serverIdFallback() {
        let model = TrayViewModelBuilder.build(hosts: [Fixture.host(label: nil, hostname: nil, serverId: "srv_example")])
        #expect(model.hostStatuses.first?.label == "srv_example")
    }

    @Test("uses the resolved name, not the raw label, for a truncated-host line")
    func truncatedUsesResolved() {
        let model = TrayViewModelBuilder.build(hosts: [Fixture.host(
            [Fixture.workspace("w1")],
            label: nil,
            hostname: "build-box.local",
            workspacesTruncated: true
        )])
        #expect(model.truncatedHosts == ["build-box"])
    }

    @Test("drops the mDNS suffix from a registry label in both the host lines and the rows")
    func labelSuffixEverywhere() {
        // The two places a host name is shown. The label is the Paseo desktop
        // app's, whose default is the machine's mDNS name, so this is the one
        // that actually reaches most menus.
        let model = TrayViewModelBuilder.build(hosts: [
            Fixture.host([Fixture.workspace("w1")], label: "build-box.local", serverId: "srv-1"),
            Fixture.host(hostId: "h2", label: "studio.localdomain", serverId: "srv-2"),
        ])
        #expect(model.hostStatuses.map(\.label) == ["build-box", "studio"])
        #expect(model.sections.first?.rows.first?.hostLabel == "build-box")
    }

    @Test("uses the resolved name for the per-row host label with more than one host")
    func rowUsesResolved() {
        let model = TrayViewModelBuilder.build(hosts: [
            Fixture.host([Fixture.workspace("w1")], label: nil, hostname: "build-box.local"),
            Fixture.host(hostId: "h2", label: "studio", serverId: "srv-2"),
        ])
        #expect(model.sections.first?.rows.first?.hostLabel == "build-box")
    }
}

struct TrayViewModelClickTargetTests {
    private func row(_ host: HostSnapshot) -> TrayWorkspaceRow? {
        TrayViewModelBuilder.build(hosts: [host]).sections.first?.rows.first
    }

    @Test("opens the workspace's only agent")
    func onlyAgent() {
        #expect(row(Fixture.host([Fixture.workspace("w1")], agents: [Fixture.agent("a1")]))?.agentId == "a1")
    }

    @Test("has no target when the workspace has no agent")
    func noAgent() {
        #expect(row(Fixture.host([Fixture.workspace("w1")], agents: []))?.agentId == nil)
    }

    @Test("ignores agents belonging to another workspace")
    func otherWorkspace() {
        #expect(row(Fixture.host([Fixture.workspace("w1")], agents: [Fixture.agent("a1", workspaceId: "w2")]))?.agentId == nil)
    }

    // Every case below is arranged so the tiebreakers would pick a different
    // agent than the rule under test.
    @Test("picks the most urgent agent by the daemon's own status priority")
    func statusPriority() {
        let target = row(Fixture.host([Fixture.workspace("w1")], agents: [
            Fixture.agent("a-idle", status: "idle", updatedAt: "2026-08-16T03:00:00.000Z"),
            Fixture.agent("b-running", status: "running", updatedAt: "2026-08-16T02:00:00.000Z"),
            Fixture.agent("z-errored", status: "error", updatedAt: "2026-08-16T01:00:00.000Z"),
        ]))
        // Last by id and oldest by updatedAt, so only priority can put it first.
        #expect(target?.agentId == "z-errored")
    }

    @Test("ranks a pending permission above an error")
    func permissionOutranksError() {
        let target = row(Fixture.host([Fixture.workspace("w1")], agents: [
            Fixture.agent("a-errored", status: "error", updatedAt: "2026-08-16T02:00:00.000Z"),
            Fixture.agent("z-asking", status: "idle", updatedAt: "2026-08-16T01:00:00.000Z", attentionReason: "permission", pendingPermissions: 1),
        ]))
        #expect(target?.agentId == "z-asking")
    }

    @Test("counts a pending permission even when the attention reason says nothing")
    func pendingPermissionCount() {
        let target = row(Fixture.host([Fixture.workspace("w1")], agents: [
            Fixture.agent("a-errored", status: "error", updatedAt: "2026-08-16T02:00:00.000Z"),
            Fixture.agent("z-asking", status: "idle", updatedAt: "2026-08-16T01:00:00.000Z", pendingPermissions: 2),
        ]))
        // The count alone is the first term of the daemon's ranking; dropping
        // the field would silently demote every agent waiting on a permission.
        #expect(target?.agentId == "z-asking")
    }

    @Test("breaks a priority tie on updatedAt, newest first, then on id")
    func tiebreakers() {
        let byTime = row(Fixture.host([Fixture.workspace("w1")], agents: [
            Fixture.agent("a-older", status: "running", updatedAt: "2026-08-16T00:00:00.000Z"),
            Fixture.agent("z-newer", status: "running", updatedAt: "2026-08-16T01:00:00.000Z"),
        ]))
        // Last by id, so only the timestamp can put it first.
        #expect(byTime?.agentId == "z-newer")

        let byId = row(Fixture.host([Fixture.workspace("w1")], agents: [
            Fixture.agent("b", status: "running", updatedAt: "2026-08-16T00:00:00.000Z"),
            Fixture.agent("a", status: "running", updatedAt: "2026-08-16T00:00:00.000Z"),
        ]))
        #expect(byId?.agentId == "a")
    }

    @Test("never targets an archived agent")
    func archivedAgent() {
        let target = row(Fixture.host([Fixture.workspace("w1")], agents: [
            // More urgent and newer, so only the archive filter can exclude it.
            Fixture.agent("gone", status: "error", updatedAt: "2026-08-16T02:00:00.000Z", archivedAt: "2026-08-16T00:00:00.000Z"),
            Fixture.agent("live", status: "idle", updatedAt: "2026-08-16T01:00:00.000Z"),
        ]))
        #expect(target?.agentId == "live")
    }
    @Test("two rows whose ids differ only in where the separator falls stay distinct")
    func rowIdentityIsNotAmbiguous() {
        // Both ids come verbatim out of another app's storage. With a `/`
        // separator these two were the same row, and SwiftUI's ForEach keys on
        // this — so one workspace would silently not render. No fixture built
        // this shape, so the slash version passed every identity test.
        let left = TrayWorkspaceRow(
            hostId: "a/b", serverId: nil, workspaceId: "c", agentId: nil,
            label: "l", projectName: "p", hostLabel: nil
        )
        let right = TrayWorkspaceRow(
            hostId: "a", serverId: nil, workspaceId: "b/c", agentId: nil,
            label: "l", projectName: "p", hostLabel: nil
        )
        #expect(left.id != right.id)
    }

}

/// The unified "Needs you" list: where the workspace buckets and the finished
/// sessions meet, deduplicate, and rank.
struct TrayNeedsYouTests {
    private func build(_ hosts: [HostSnapshot]) -> TrayViewModel {
        TrayViewModelBuilder.build(hosts: hosts)
    }

    @Test("merges a finished session and its workspace's attention bucket into one entry")
    func deduplicatesFinishedAndAttention() throws {
        // The workspace says ready-to-review and its agent says finished and
        // unread. Two rows for one fact is the duplication this list exists
        // to remove; the session entry wins because it is the deeper link —
        // the only one whose click clears the unread flag.
        let workspace = Fixture.workspace("w1", status: "attention")
        let agent = Fixture.agent("a1", requiresAttention: true, attentionReason: "finished")
        let model = build([Fixture.host([workspace], agents: [agent])])

        #expect(model.needsYou.count == 1)
        let entry = try #require(model.needsYou.first)
        #expect(entry.kind == .finished)
        #expect(entry.target.agentId == "a1")
        #expect(entry.title == "a1")
        #expect(model.count == 1)
    }

    @Test("keeps a needs-input workspace beside a finished session in the same workspace")
    func doesNotMergeAcrossKinds() {
        // The workspace is waiting on input while another of its sessions has
        // finished unread. Merging these would hide the more urgent ask, so
        // only the attention/finished pair collapses.
        let workspace = Fixture.workspace("w1", status: "needs_input")
        let finished = Fixture.agent("done", workspaceId: "w1", requiresAttention: true, attentionReason: "finished")
        let model = build([Fixture.host([workspace], agents: [finished])])

        #expect(model.needsYou.map(\.kind) == [.needsInput, .finished])
        #expect(model.count == 2)
    }

    @Test("keeps a read conversation out of the list even when its workspace is ready to review")
    func readSessionLeavesWorkspaceEntry() {
        // The agent's conversation was opened, so the unread flag is gone —
        // but the daemon still ranks the workspace ready-to-review. The
        // workspace entry stands, carrying the workspace's own name.
        let workspace = Fixture.workspace("w1", name: "fix-login", status: "attention")
        let acknowledged = Fixture.agent("a1", requiresAttention: false, attentionReason: "finished")
        let model = build([Fixture.host([workspace], agents: [acknowledged])])

        #expect(model.needsYou.count == 1)
        #expect(model.needsYou.first?.title == "fix-login")
    }

    @Test("ranks needs-input above failed above finished, then newest first")
    func rankingWithinKind() {
        let model = build([Fixture.host([
            Fixture.workspace("c1", status: "attention", activityAt: "2026-08-16T05:00:00.000Z"),
            Fixture.workspace("b1", status: "failed"),
            Fixture.workspace("a1", status: "needs_input"),
            Fixture.workspace("c2", status: "attention", activityAt: "2026-08-16T06:00:00.000Z"),
        ])])
        #expect(model.needsYou.map(\.target.workspaceId) == ["a1", "b1", "c2", "c1"])
    }

    @Test("leaves a disconnected host's entries out entirely")
    func disconnectedHostExcluded() {
        let host = Fixture.host([Fixture.workspace("w1", status: "needs_input")], status: .disconnected)
        #expect(build([host]).needsYou.isEmpty)
    }

    @Test("ignores an archived finished agent")
    func archivedAgentExcluded() {
        let agent = Fixture.agent("gone", requiresAttention: true, attentionReason: "finished", archivedAt: "2026-08-16T00:00:00Z")
        #expect(build([Fixture.host([Fixture.workspace("w1")], agents: [agent])]).needsYou.isEmpty)
    }

    @Test("a finished entry carries its workspace name for the subtitle")
    func carriesWorkspaceName() {
        let agent = Fixture.agent("a1", workspaceId: "w1", requiresAttention: true, attentionReason: "finished")
        let model = build([Fixture.host([Fixture.workspace("w1", name: "fix-login")], agents: [agent])])
        #expect(model.needsYou.first?.workspaceName == "fix-login")
    }

    @Test("a running workspace without a visible agent joins the running list under its own name")
    func runningWorkspaceFallback() {
        // The workspace's agent rows fell off a capped page. Dropping the
        // workspace would make a busy fleet read as idle, so the workspace
        // itself stands in; the deep link still opens it.
        let model = build([Fixture.host([Fixture.workspace("w1", name: "fix-login", status: "running")])])
        #expect(model.runningSessions.map(\.title) == ["fix-login"])
        #expect(model.runningSessions.first?.target.agentId == nil)
        #expect(model.icon == .running)
    }

    @Test("does not duplicate a running workspace that already has a session entry")
    func runningWorkspaceNoDuplicate() {
        let workspace = Fixture.workspace("w1", name: "fix-login", status: "running")
        let agent = Fixture.agent("a1", workspaceId: "w1", status: "running")
        let model = build([Fixture.host([workspace], agents: [agent])])
        #expect(model.runningSessions.count == 1)
        #expect(model.runningSessions.first?.target.agentId == "a1")
    }
}
