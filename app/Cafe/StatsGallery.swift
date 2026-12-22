import SwiftUI

struct StatsGallery: View {
    let shots: [Shot]
    @State private var photos: [Shot] = []
    @State private var focus: Shot?
    @State private var compared: Shot?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatsHeading(L("Tes progrès en latte art", "Your latte art progress"))
            if photos.isEmpty {
                ContentUnavailableView(L("Pas encore de photo", "No photos yet"), systemImage: "camera",
                                       description: Text(L("Ajoute une photo depuis l’historique ou le QR code après ton latte.",
                                                           "Add a photo from History or the QR code after a latte.")))
            } else {
                if photos.count > 1, let first = photos.last, let latest = photos.first {
                    Caps(L("Première photo et dernière photo", "First and latest photos"))
                    HStack(alignment: .top) {
                        tile(first)
                        tile(latest)
                    }
                    Divider()
                }
                Caps(L("Galerie", "Gallery") + " · \(photos.count)")
                Text(L("Choisis deux photos pour les comparer. Les étoiles indiquent la note du café.",
                       "Select two photos to compare them. Stars show your coffee rating.")).font(.footnote)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 16) {
                    ForEach(photos) { shot in tile(shot) }
                }
            }
        }
        .task(id: shots.map(\.t)) {
            let input = shots
            let rows = await Task.detached(priority: .utility) { input.filter { LattePhotos.exists($0) }.sorted { $0.t > $1.t } }.value
            if !Task.isCancelled { photos = rows }
        }
        .sheet(item: $focus) { photo in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        StatsPhoto(shot: photo, full: true)
                        if let compared { StatsPhoto(shot: compared, full: true) }
                        if photos.count > 1 {
                            Menu(L("Comparer avec…", "Compare with…")) {
                                ForEach(photos.filter { $0.id != photo.id }) { shot in
                                    Button(shot.date?.formatted(date: .abbreviated, time: .shortened) ?? shot.drink) { compared = shot }
                                }
                            }.buttonStyle(BoxButtonStyle())
                        }
                    }.padding()
                }
                .navigationTitle("Latte art").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(L("Fermer", "Done")) { focus = nil } }
            }
        }
    }

    private func tile(_ shot: Shot) -> some View {
        Button { compared = nil; focus = shot } label: { StatsPhoto(shot: shot, full: false) }.buttonStyle(.plain)
    }
}

private struct StatsPhoto: View {
    @Environment(Hub.self) private var hub
    let shot: Shot
    let full: Bool
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.ink.opacity(0.06).aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: full ? .fit : .fill) }
                }.clipped()
            if let date = shot.date {
                Text(date.formatted(.dateTime.day().month(.abbreviated).year().locale(Lang.locale))).font(.mono(12))
            }
            HStack {
                Text(shot.n ?? shot.drink).font(.title(15))
                if hub.rating(shot) > 0 { Label("\(hub.rating(shot))", systemImage: "star.fill").font(.caption) }
            }
            if full { Text(shot.summary).font(.mono(12)) }
        }
        .task(id: shot.id) {
            let raw = UIImage(contentsOfFile: LattePhotos.url(for: shot).path)
            image = full ? raw : await raw?.byPreparingThumbnail(ofSize: CGSize(width: 520, height: 520))
        }
    }
}
