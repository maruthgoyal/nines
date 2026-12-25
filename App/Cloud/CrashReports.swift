import Foundation
import MetricKit

/// iOS writes these after a crash or a hang and hands them over at the next launch. They say where in the
/// code it happened and nothing about the person, and they're sent without an account.
final class CrashReports: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReports()

    func start() {
        guard Sandbox.name == nil else { return }
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads where !(p.crashDiagnostics ?? []).isEmpty || !(p.hangDiagnostics ?? []).isEmpty {
            guard let report = try? JSON(parsing: p.jsonRepresentation()) else { continue }
            let first: MXDiagnostic? = p.crashDiagnostics?.first ?? p.hangDiagnostics?.first
            let body = JSON.obj(["app_version": .string(first?.applicationVersion ?? Server.appVersion), "os_version": .string(first?.metaData.osVersion ?? ""), "report": report])
            Task { try? await Server().call("POST", "/v1/crashes", body) }
        }
    }
}
