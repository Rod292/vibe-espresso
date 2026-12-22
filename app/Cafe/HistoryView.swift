import PhotosUI
import SwiftUI

struct HistoryView: View {
    @Environment(Hub.self) private var hub
    @Binding var photoRequest: Int?
    private enum Filter { case all, milk, review }
    @State private var filter = Filter.all
    @State private var showLibrarySheet = false
    @State private var selected: Shot?
    @State private var deleting: Shot?
    @State private var confirming: Shot?
    @State private var ignored = Set(UserDefaults.standard.array(forKey: "ignoredCycles") as? [Int] ?? [])
    @State private var photoFor: Shot?
    @State private var cameraDenied = false
    @State private var choiceFor: Shot?        // the shot we are asking about: camera or photo library
    @State private var libraryFor: Shot?
    @State private var showLibrary = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var photoStamp = 0  // forces the thumbnails to reload after a photo

    private var monthShots: [Shot] {
        let calendar = Calendar.current
        return hub.shots.filter { $0.date.map { calendar.isDate($0, equalTo: .now, toGranularity: .month) } ?? false }
    }

    var body: some View {
        let review = hub.unconfirmed.filter { !ignored.contains($0.t) }
        let shots = hub.shots.filter { filter != .milk || $0.isMilkDrink }
        VStack(spacing: 0) {
            TopBar(pill: L("Historique", "History"), detail: Date.now.formatted(.dateTime.month(.wide).locale(Lang.locale))) {
                Button { showLibrarySheet = true } label: {
                    Label(L("Bibliothèque et budget", "Library and costs"), systemImage: "books.vertical")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
            }
            OfflineBanner()
            HStack(spacing: 0) {
                stat("\(monthShots.count)", "Shots")
                Rectangle().fill(Color.ink).frame(width: 1)
                stat("\(monthShots.filter { $0.isMilkDrink }.count)", L("Avec lait", "With milk"))
                Rectangle().fill(Color.ink).frame(width: 1)
                stat("\(Int(monthShots.reduce(0) { $0 + ($1.d ?? 18) }))", L("g de grains", "g of beans"))
            }
            .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(Color.ink).frame(height: 2)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Picker(L("Filtrer", "Filter"), selection: $filter) {
                        Text(L("Tout", "All")).tag(Filter.all)
                        Text(L("Avec lait", "With milk")).tag(Filter.milk)
                        Text(L("À vérifier", "Review") + (review.isEmpty ? "" : " · \(review.count)")).tag(Filter.review)
                    }.pickerStyle(.segmented).padding(.vertical, 14)
                    if filter == .review {
                        Text(review.isEmpty
                             ? L("Aucun cycle à vérifier.", "No cycles to review.")
                             : L("Ces cycles sans pesée suffisante n’ont consommé aucune dose dans le suivi.", "No beans were deducted for these cycles with insufficient weight data."))
                            .font(.bodyText(15)).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12)
                        ForEach(review) { cycle in
                            reviewRow(cycle)
                        }
                    } else {
                        if shots.isEmpty {
                            Text(L("Aucune extraction pour ce filtre.", "No shots match this filter.")).padding(.vertical, 12)
                        }
                        ForEach(shots) { shot in row(shot) }
                    }
                }
                .padding(.horizontal, 20)
            }
            .refreshable { await hub.refreshShots() }
        }
        .onChange(of: photoRequest, initial: true) { _, t in
            guard let t else { return }
            takePhoto(hub.shots.first(where: { $0.t == t }) ?? Shot(t: t))
            photoRequest = nil
        }
        .sheet(isPresented: $showLibrarySheet) { CoffeeLibrary() }
        .sheet(item: $selected) { shot in
            ShotDetail(shot: shot) { Task { await hub.delete(shot) } }
                .presentationDetents([.medium, .large])
        }
        .alert(L("Retirer cette extraction ?", "Remove this shot?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { shot in
            Button(L("Supprimer", "Delete"), role: .destructive) { Task { await hub.delete(shot) } }
            Button(L("Annuler", "Cancel"), role: .cancel) {}
        } message: { shot in
            Text(L("La dose sera rendue au sachet \(shot.n ?? "").", "The dose will be returned to \(shot.n ?? "")."))
        }
        .alert(L("C’était un café ?", "Was this coffee?"), isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { shot in
            Button(L("Compter", "Count shot")) { Task { await hub.confirm(shot) } }
            Button(L("Annuler", "Cancel"), role: .cancel) {}
        } message: { shot in
            Text(L("Retirer \(fr(shot.d ?? 18)) g du sachet \(shot.n ?? "") ?", "Deduct \(fr(shot.d ?? 18)) g from \(shot.n ?? "")?"))
        }
        .cameraDeniedAlert($cameraDenied)
        .confirmationDialog(L("Photo du latte", "Latte photo"), isPresented: Binding(get: { choiceFor != nil }, set: { if !$0 { choiceFor = nil } }),
                            titleVisibility: .visible, presenting: choiceFor) { shot in
            Button(L("Prendre une photo", "Take a photo")) { takePhoto(shot) }
            Button(L("Choisir dans la photothèque", "Choose from library")) { pickFromLibrary(shot) }
        }
        .photosPicker(isPresented: $showLibrary, selection: $pickedItem, matching: .images)
        .onChange(of: pickedItem) { _, item in
            guard let item, let shot = libraryFor else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let jpeg = UIImage(data: data)?.reducedJPEG() {
                    LattePhotos.save(jpeg, for: shot)
                    photoStamp += 1
                }
                pickedItem = nil
            }
        }
        .fullScreenCover(item: $photoFor) { shot in
            CameraPicker { jpeg in
                LattePhotos.save(jpeg, for: shot)
                photoStamp += 1
            }
            .ignoresSafeArea()
        }
    }

    private func reviewRow(_ shot: Shot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(shot.n ?? "—").font(.title(22))
            Text([shot.date?.formatted(date: .abbreviated, time: .shortened), shot.summary].compactMap { $0 }.joined(separator: " · ")).font(.mono(13))
            HStack {
                Button(L("Ignorer", "Ignore")) {
                    ignored.insert(shot.t)
                    UserDefaults.standard.set(Array(ignored), forKey: "ignoredCycles")
                }.buttonStyle(BoxButtonStyle())
                Button(L("C’était un café", "Count as coffee")) { confirming = shot }
                    .buttonStyle(BoxButtonStyle(filled: true)).disabled(!hub.reachable || !hub.pending.isEmpty)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
            .overlay(alignment: .top) { Rectangle().frame(height: 1) }
    }

    private func pickFromLibrary(_ shot: Shot) {
        libraryFor = shot
        showLibrary = true
    }

    private func takePhoto(_ shot: Shot) {
        Task {
            if await CameraAccess.ready() { photoFor = shot } else { cameraDenied = true }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.doto(40)).lineLimit(1).minimumScaleFactor(0.5)
            Caps(label)
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ shot: Shot) -> some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnail(shot)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(shot.drink) · \(shot.n ?? L("sans café", "no coffee"))")
                    .font(.title(18)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(shot.summary).font(.mono(13))
                HStack {
                    VerdictTag(shot: shot)
                    if hub.rating(shot) > 0 {
                        Label(String(hub.rating(shot)), systemImage: "star.fill").font(.mono(13))
                    }
                    Spacer()
                    if let date = shot.date {
                        Text(date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Lang.locale)))
                            .font(.mono(11)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Image(systemName: "chevron.right").font(.caption)
                }
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Color.ink).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { selected = shot }
        .accessibilityAction(named: Text(L("Détails", "Details"))) { selected = shot }
        .contextMenu {
            Menu(L("Changer de boisson", "Change drink")) {
                ForEach(Shot.drinks, id: \.self) { name in
                    Button(name) { Task { await hub.correctDrink(shot, to: name) } }
                }
            }
            Button(L("Prendre une photo", "Take a photo")) { takePhoto(shot) }
            Button(L("Choisir dans la photothèque", "Choose from library")) { pickFromLibrary(shot) }
            Button(L("Supprimer ce shot", "Delete this shot"), role: .destructive) { deleting = shot }
        }
    }

    @ViewBuilder private func thumbnail(_ shot: Shot) -> some View {
        let side: CGFloat = 76
        if LattePhotos.exists(shot), let image = UIImage(contentsOfFile: LattePhotos.url(for: shot).path) {
            Button { choiceFor = shot } label: {
                Image(uiImage: image).resizable().scaledToFill().frame(width: side, height: side).clipped()
                    .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 2))
            }
            .id(photoStamp)
            .accessibilityLabel(L("Photo du latte, toucher pour la remplacer", "Latte photo, tap to replace it"))
        } else if shot.isMilkDrink {
            Button { choiceFor = shot } label: {
                miniCurve(shot, photo: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Ajouter une photo du latte art", "Add a latte art photo"))
        } else {
            miniCurve(shot, photo: false).accessibilityHidden(true)
        }
    }

    private func miniCurve(_ shot: Shot, photo: Bool) -> some View {
        let side: CGFloat = 76
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Image(systemName: photo ? "camera.fill" : (shot.drink == "Americano" ? "mug.fill" : "cup.and.saucer.fill"))
                    .font(.system(size: 13)).foregroundStyle(photo ? Color.accent : Color.ink)
                Spacer(minLength: 0)
                if let y = shot.y { Text("\(fr(y, 0)) g").font(.mono(11, bold: true)) }
            }
            if let w = shot.w, w.count > 1 {
                ShotThumbnail(shot:shot)
            } else {
                Spacer(minLength: 0)
                Text("\(fr(shot.s ?? 0)) s").font(.mono(12))
            }
        }
        .padding(9).frame(width: side, height: side)
        .background(Color.ink.opacity(0.045))
    }
}

private struct ShotDetail: View {
    @Environment(Hub.self) private var hub
    @Environment(\.dismiss) private var dismiss
    let shot: Shot
    let remove: () -> Void
    @State private var confirmRemoval = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let date = shot.date { Caps(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Lang.locale))) }
                    Menu {
                        ForEach(Shot.drinks, id: \.self) { name in
                            Button {
                                dismiss()
                                Task { await hub.correctDrink(shot, to: name) }
                            } label: {
                                if name == shot.drink { Label(name, systemImage: "checkmark") }
                                else { Text(name) }
                            }
                        }
                    } label: {
                        HStack {
                            Text(shot.drink).font(.title(20))
                            Spacer()
                            Label(L("Modifier", "Edit drink"), systemImage: "chevron.down").font(.bodyText(15))
                        }.padding(.horizontal, 12).frame(minHeight: 46)
                            .overlay(Rectangle().strokeBorder(Color.ink, lineWidth: 1))
                    }
                    Text(shot.n ?? "—").font(.title(34))
                    Text(shot.summary).font(.mono(15, bold: true))
                    if let w = shot.w, w.count > 1 {
                        ExtractionPlot(shot: shot)
                    }
                    if let y = shot.y, let dose = shot.d, dose > 0 {
                        Text("\(fr(dose)) g → \(fr(y)) g   ·   1:\(fr(y / dose))").font(.mono(15))
                    }
                    Text(shot.manual == true ? L("Ajout manuel", "Manually confirmed") : shot.advice).font(.title(19))
                    Divider()
                    if let cost = hub.beanCost(shot) {
                        Text(L("Coût des grains", "Bean cost") + " · " + money(cost)).font(.mono(14))
                    }
                    ShotRating(shot: shot)
                    TasteControl(shot: shot)
                    if let image = UIImage(contentsOfFile: LattePhotos.url(for: shot).path) {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                    Button(L("Supprimer ce shot", "Delete this shot"), role: .destructive) { confirmRemoval = true }
                        .frame(minHeight: 44)
                }.padding(20)
            }
            .toolbar { Button(L("Fermer", "Close")) { dismiss() } }
            .confirmationDialog(L("Restituer la dose et retirer ce café ?", "Return the dose and remove this shot?"), isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button(L("Supprimer", "Delete"), role: .destructive) { dismiss(); remove() }
            }
        }.tint(.ink)
    }
}
