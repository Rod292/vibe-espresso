import SwiftUI
import PhotosUI

struct CoffeeScanner: View {
    @Binding var draft: CoffeeDraft
    @State private var front: Data?
    @State private var back: Data?
    @State private var link = ""
    @State private var excerpt = ""
    @State private var reading = false
    @State private var settings = false
    @State private var error: String?

    private var empty: Bool {
        front == nil && back == nil && (link + excerpt).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("Lis ton sachet", "Scan your bag")).font(.title(34))
                Text(L("Cadre l’étiquette à plat, sans reflet. Une seule face suffit si tout est lisible.",
                       "Frame the label flat, without glare. One side is enough if the details are clear."))
                HStack(alignment: .top, spacing: 14) {
                    BagPhoto(title: L("Recto", "Front"), data: $front)
                    BagPhoto(title: L("Verso", "Back"), data: $back)
                }
                Divider()
                Caps(L("Fiche du torréfacteur", "Roaster’s product page"))
                TextField(L("Lien public du café", "Public coffee page URL"), text: $link)
                    .textContentType(.URL).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .padding(12).overlay(Rectangle().strokeBorder(Color.ink))
                DisclosureGroup(L("Ou coller le texte", "Or paste the text")) {
                    TextField(L("Description du café…", "Coffee description…"), text: $excerpt, axis: .vertical)
                        .lineLimit(4...9).padding(10).background(Color.ink.opacity(0.05))
                    Text(L("Le texte collé remplace la lecture de la page.", "Pasted text takes priority over loading the page."))
                        .font(.footnote).foregroundStyle(Color.mute)
                }
                Text(L("Les photos et le texte sont envoyés à Claude pour préremplir la fiche. Vérifie les informations avant d’enregistrer.",
                       "Photos and text go to Claude to fill in the form. Review the details before saving."))
                    .font(.bodyText(14)).foregroundStyle(Color.mute)
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.bodyText(15))
                    Button(L("Réglages de Claude", "Claude settings")) { settings = true }.frame(minHeight: 44)
                }
                Button {
                    if Keychain.apiKey == nil { settings = true }
                    else { reading = true }
                } label: {
                    HStack {
                        if reading { ProgressView().tint(Color.paper) }
                        Text(reading ? L("Lecture…", "Reading…") : L("Préremplir la fiche", "Fill in details"))
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(BoxButtonStyle(filled: true)).disabled(empty).opacity(empty ? 0.5 : 1)
                Button(L("Saisir à la main", "Enter manually")) { draft.scan = false }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.padding(20).disabled(reading)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $settings) { AssistantSettings() }
        .task(id: reading) {
            guard reading else { return }
            error = nil
            defer { reading = false }
            do {
                let info = try await Claude.readCoffee(front: front, back: back, link: link, excerpt: excerpt)
                try Task.checkCancellation()
                if let result = CoffeeDraft.imported(info) { draft = result }
                else { error = L("Aucun détail lisible. Essaie une photo plus nette ou saisis le café à la main.",
                                 "No legible details. Try a clearer photo or enter the coffee manually.") }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

private struct BagPhoto: View {
    let title: String
    @Binding var data: Data?
    @State private var camera = false
    @State private var denied = false
    @State private var item: PhotosPickerItem?
    @State private var failed = false
    @State private var requesting = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                requesting = true
                Task {
                    if await CameraAccess.ready() { camera = true } else { denied = true }
                    requesting = false
                }
            } label: {
                ZStack {
                    Rectangle().fill(Color.ink.opacity(0.04))
                    if let data, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "camera.viewfinder").font(.title)
                            Text(title).font(.mono(14, bold: true))
                        }
                    }
                }
                .frame(height: 140).clipped().contentShape(Rectangle())
            }
            .disabled(requesting || item != nil)
            .accessibilityLabel(title + " · " + L("Photographier", "Take photo"))
            HStack(spacing: 0) {
                PhotosPicker(selection: $item, matching: .images) {
                    Label(L("Photos", "Photos"), systemImage: "photo").font(.bodyText(14))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityLabel(title + " · " + L("Photothèque", "Photo library"))
                if data != nil {
                    Button { data = nil } label: {
                        Label(L("Retirer", "Remove") + " · " + title, systemImage: "xmark.circle")
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                }
            }
            if failed { Text(L("Photo illisible", "Unreadable photo")).font(.footnote) }
        }
        .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 1.5).allowsHitTesting(false))
        .cameraDeniedAlert($denied)
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { jpeg in data = jpeg; failed = false }.ignoresSafeArea()
        }
        .task(id: item) {
            guard let item else { return }
            defer { if self.item == item { self.item = nil } }
            guard let raw = try? await item.loadTransferable(type: Data.self), !Task.isCancelled,
                  let jpeg = UIImage(data: raw)?.reducedJPEG() else { failed = !Task.isCancelled; return }
            data = jpeg
            failed = false
        }
    }
}
