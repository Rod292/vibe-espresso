import SwiftUI

struct Diagnostics: View {
    @Environment(Hub.self) private var hub
    @State private var retry: Hub.PendingAction?
    private var report: [String:Any] {
        guard let data = hub.rawState, let values = try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return [:] }
        return values
    }
    var body: some View {
        List {
            Section(L("Dernier état reçu","Latest status")) {
                LabeledContent("Dial",value:report["firmware"] as? String ?? "—")
                LabeledContent("E-ink",value:report["screen_fw"] as? String ?? "—")
                LabeledContent(L("Affichage","Display"),value:report["screen_mode"] as? String ?? "—")
                if let v = report["vib_idle_max"] as? Double {
                    LabeledContent(L("Vibration au repos · max","Idle vibration · max"),value:fr(v)+" mg")
                }
                if let t = report["screen_max_c"] as? Double {
                    LabeledContent(L("Écran · maximum","Screen · peak"),value:fr(t)+" °C")
                }
                LabeledContent(L("En attente","Pending"),value:String(hub.pending.count))
                if let error = hub.syncError { Text(error) }
            }
            Section(L("Envois refusés","Rejected changes")) {
                if hub.failedActions.isEmpty { Text(L("Aucun refus","No rejected changes")) }
                ForEach(hub.failedActions,id:\.token) { action in
                    VStack(alignment:.leading,spacing:6) {
                        Text(action.path).font(.mono(12))
                        if let status = action.status { Text("HTTP \(status)") }
                        if let data = action.body, let text = String(data:data,encoding:.utf8) { Text(text).font(.caption).textSelection(.enabled) }
                        Button(L("Réessayer","Retry")) { retry = action }.buttonStyle(.borderless)
                    }.swipeActions { Button(L("Ignorer","Dismiss"),role:.destructive) { hub.discardFailed(action) } }
                }
            }
        }
        .navigationTitle(L("Diagnostic","Diagnostics"))
        .confirmationDialog(L("Renvoyer cette modification au Dial ?","Send this change again?"),isPresented:Binding(get:{retry != nil},set:{ if !$0 { retry = nil } }),titleVisibility:.visible,presenting:retry) { action in
            Button(L("Renvoyer","Send again")) { Task { await hub.retryFailed(action) } }
        } message: { action in Text(action.path) }
    }
}
