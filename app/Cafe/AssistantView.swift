import SwiftUI

struct AssistantView: View {
    @Environment(Hub.self) private var hub
    @Environment(Assistant.self) private var assistant
    @State private var showSettings = false
    @State private var showCamera = false
    @State private var cameraDenied = false
    @State private var confirmReset = false
    @State private var hasKey = Keychain.apiKey != nil
    @FocusState private var focused: Bool

    /// Questions offered when the conversation is empty: the button title and the question it sends.
    private var suggestions: [(title: String, prompt: String)] {
        [
            (L("Mon dernier shot", "My last shot"), L("Que penses-tu de mon dernier shot, et que dois-je changer pour le prochain ?", "What do you think of my last shot, and what should I change for the next one?")),
            (L("Ma mouture", "My grind"), L("Compare mes derniers essais au même réglage sur le sachet en cours. Est-ce que le résultat est régulier ? Faut-il vraiment bouger la bague ?", "Compare recent shots at this grind on my current bag. Are they consistent enough to justify changing the grind?")),
            (L("Avec du lait", "With milk"), L("Quel café en stock choisir avec du lait, et pourquoi ?", "Which bag should I use with milk and why?")),
            (L("Mes préférences", "My preferences"), L("D’après mes notes, quels arômes est-ce que je préfère et que devrais-je racheter ?", "Which flavours do I prefer based on my ratings, and what should I buy again?")),
            (L("En filtre", "Filter coffee"), L("Parmi mes sachets, lequel essayer en filtre et avec quelle recette ?", "Which of my bags should I try as filter, and with what recipe?")),
            ("Latte art", L("Donne-moi les bases pour réussir un cœur en latte art avec ma machine.", "Give me the basics for pouring a latte art heart with my machine.")),
            (L("Trop acide", "Too sour"), L("Mon dernier espresso est trop acide. Que dois-je changer ?", "My last espresso is too sour. What should I change?")),
            (L("Trop amer", "Too bitter"), L("Mon dernier espresso est trop amer. Que dois-je changer ?", "My last espresso is too bitter. What should I change?")),
            (L("Détartrage", "Descaling"), L("Quand et comment détartrer ma machine ?", "When and how should I descale my machine?")),
        ]
    }

    var body: some View {
        @Bindable var assistant = assistant
        VStack(spacing: 0) {
            TopBar(pill: "Assistant", detail: hub.shots.isEmpty ? "" : L("connaît tes \(min(25, hub.shots.count)) shots", "knows your \(min(25, hub.shots.count)) shots")) {
                HStack(spacing: 14) {
                    if !assistant.messages.isEmpty {
                        Button(L("Effacer", "Clear")) { confirmReset = true }.font(.mono(12, bold: true)).foregroundStyle(Color.ink).frame(minHeight: 44)
                    }
                    Button(L("Réglages", "Settings")) { showSettings = true }.font(.mono(12, bold: true)).foregroundStyle(Color.ink).frame(minHeight: 44)
                }
            }
            if !hasKey {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Ajoute ta clé API Claude pour poser tes questions.", "Add your Claude API key to ask questions.")).font(.title(20))
                    Text(L("Elle reste sur ce téléphone, dans le trousseau, et ne sert qu'à appeler Claude.", "It stays on this phone, in the keychain, and is only used to call Claude."))
                    Button(L("Ajouter ma clé", "Add my key")) { showSettings = true }.buttonStyle(BoxButtonStyle(filled: true))
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
            } else {
                conversation
                composer(draft: $assistant.draft)
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: { hasKey = Keychain.apiKey != nil }) { AssistantSettings() }
        .cameraDeniedAlert($cameraDenied)
        .confirmationDialog(L("Effacer la discussion ?", "Clear the conversation?"), isPresented: $confirmReset, titleVisibility: .visible) {
            Button(L("Effacer", "Clear"), role: .destructive) { assistant.reset() }
        }
        .fullScreenCover(isPresented: $showCamera) { CameraPicker { assistant.pendingImage = $0 }.ignoresSafeArea() }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    if assistant.messages.isEmpty {
                        Text(L("Pose une question sur ton café, ton lait ou ta machine. Je connais tes sachets et tes derniers shots.", "Ask about your coffee, your milk or your machine. I know your bags and your latest shots."))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(assistant.messages) { message in bubble(message).id(message.id) }
                    if assistant.sending && assistant.messages.last?.role == .user {
                        Text("…").font(.doto(28)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let error = assistant.error {
                        Text(error).font(.bodyText(14)).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color.accent)
                    }
                    Color.clear.frame(height: 1).id("fin")
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { proxy.scrollTo("fin", anchor: .bottom) }
            .onChange(of: assistant.messages.last?.text) { _, _ in proxy.scrollTo("fin", anchor: .bottom) }
            .onChange(of: assistant.messages.count) { _, _ in
                withAnimation { proxy.scrollTo("fin", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func bubble(_ message: ChatMessage) -> some View {
        let mine = message.role == .user
        // Replies may contain bold or italics in Markdown.
        let rich = (try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(message.text)
        VStack(alignment: .leading, spacing: 8) {
            if let jpeg = message.imageJPEG, let image = UIImage(data: jpeg) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180)
            }
            Text(rich).textSelection(.enabled)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .foregroundStyle(mine ? Color.paper : Color.ink)
        .background(mine ? Color.ink : Color.paper)
        .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 2))
        .frame(maxWidth: 310, alignment: mine ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func composer(draft: Binding<String>) -> some View {
        VStack(spacing: 10) {
            if assistant.messages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.title) { item in
                            Button(item.title) { assistant.send(item.prompt, hub: hub) }.buttonStyle(BoxButtonStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            if assistant.pendingImage != nil {
                HStack {
                    Text(L("PHOTO JOINTE", "PHOTO ATTACHED")).font(.mono(11, bold: true))
                    Spacer()
                    Button(L("Retirer", "Remove")) { assistant.pendingImage = nil }.font(.mono(11, bold: true)).foregroundStyle(Color.ink).frame(minHeight: 44)
                }
                .padding(.horizontal, 20)
            }
            HStack(spacing: 8) {
                TextField(L("Pose ta question", "Ask your question"), text: draft, axis: .vertical)
                    .lineLimit(1...4).focused($focused)
                    .padding(.horizontal, 12).frame(minHeight: 48)
                    .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 2))
                Button { Task { if await CameraAccess.ready() { showCamera = true } else { cameraDenied = true } } } label: {
                    Image(systemName: "camera").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.ink)
                        .frame(width: 48, height: 48).overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 2))
                }
                .accessibilityLabel(L("Joindre une photo", "Attach a photo"))
                Button(L("Envoyer", "Send")) {
                    assistant.send(assistant.draft, hub: hub)
                    focused = false
                }
                .buttonStyle(BoxButtonStyle(filled: true))
                .disabled(assistant.sending || (assistant.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && assistant.pendingImage == nil))
            }
            .padding(.horizontal, 20)
        }
        .padding(.vertical, 12)
    }
}

struct AssistantSettings: View {
    @Environment(Hub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    @State private var key = Keychain.apiKey ?? ""
    @State private var host = ""
    @State private var lang = "fr"

    var body: some View {
        NavigationStack {
            Form {
                CompanionSettings()
                Section {
                    NavigationLink(L("Diagnostic et synchronisation","Diagnostics and sync")) { Diagnostics() }
                    NavigationLink(L("Sauvegardes et exports", "Backups and exports")) { VaultView() } }
                Section {
                    Picker(L("Langue", "Language"), selection: $lang) {
                        Text("Français").tag("fr")
                        Text("English").tag("en")
                    }
                } footer: {
                    Text(L("Change aussi la langue du Dial et de l'écran.", "Also changes the language of the Dial and the screen."))
                }
                Section {
                    SecureField("sk-ant-…", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text(L("Clé API Claude", "Claude API key"))
                } footer: {
                    Text(L("À créer sur console.anthropic.com. Elle reste dans le trousseau de ce téléphone. Les questions sont facturées sur ton compte.", "Create it on console.anthropic.com. It stays in this phone's keychain. Questions are billed to your account."))
                }
                Section {
                    TextField("espresso-hub.local", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                } header: {
                    Text(L("Adresse du Dial", "Dial address"))
                } footer: {
                    Text(L("Laisse espresso-hub.local, ou mets son adresse IP si le téléphone ne le trouve pas.", "Keep espresso-hub.local, or enter its IP address if the phone cannot find it."))
                }
            }
            .navigationTitle(L("Réglages", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Enregistrer", "Save")) {
                        Keychain.apiKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
                        hub.host = trimmed.isEmpty ? "espresso-hub.local" : trimmed
                        let chosen = lang
                        dismiss()
                        if chosen != hub.lang { Task { await hub.setLanguage(chosen) } }
                    }
                }
            }
            .onAppear { host = hub.host; lang = hub.lang }
        }
        .tint(.ink)
    }
}
