// The phone app's screens: Documents, ChatGPT, To-do (the frame, Home, System and per-app settings: Shell.swift;
// the look: Theme.swift).
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ComposeSheet: View {
    @EnvironmentObject var glasses: Glasses
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Shows live on the glasses. Send here, or tap on the glasses.")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("Prompt", text: Binding(get: { glasses.compose?.text ?? "" },
                                                  set: { glasses.compose?.text = $0 }), axis: .vertical)
                    .lineLimit(3 ... 12)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                Spacer()
            }
            .padding()
            .navigationTitle(glasses.compose?.title ?? "Prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { glasses.cancelCompose() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { glasses.lens.sendCompose() }
                        .disabled((glasses.compose?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}


// MARK: Glasses

// MARK: To-do

struct TodoTab: View {
    @EnvironmentObject var todos: Todos
    @State private var new = ""

    var body: some View {
        let open = todos.sorted.filter { !$0.done }
        let done = todos.sorted.filter(\.done)
            List {
                Section {
                    HStack {
                        TextField("Add a to-do", text: $new).onSubmit(add)
                        Button("Add", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } footer: {
                    Text("Also on the glasses (Apps → To-do: tap = done, hold = add by voice), and Ghost can add to it (4 taps).")
                }
                Section("To do (\(open.count))") {
                    ForEach(open) { row($0) }
                        .onDelete { idx in idx.map { open[$0].id }.forEach(todos.remove) }
                }
                if !done.isEmpty {
                    Section("Done") {
                        ForEach(done) { row($0) }
                            .onDelete { idx in idx.map { done[$0].id }.forEach(todos.remove) }
                        Button("Clear done", role: .destructive) { todos.clearDone() }
                    }
                }
            }
            .ghostList()
    }

    private func row(_ t: Todo) -> some View {
        Button { todos.toggle(t.id) } label: {
            HStack {
                Image(systemName: t.done ? "checkmark.circle.fill" : "circle")
                Text(t.text).strikethrough(t.done).foregroundStyle(t.done ? .secondary : .primary)
            }
        }
        .buttonStyle(.plain)
    }

    private func add() {
        todos.add(new)
        new = ""
    }
}

// MARK: Documents

struct DocumentsTab: View {
    @EnvironmentObject var library: Library
    @State private var picking = false
    @State private var errors: [String] = []

    static let types: [UTType] = [.pdf, .plainText, .text] + [UTType(filenameExtension: "md"), UTType(filenameExtension: "markdown")].compactMap { $0 }

    var body: some View {
            List {
                Section {
                    Button { picking = true } label: { Label("ADD FILE · .pdf .txt .md", systemImage: "plus") }
                        .font(Ghost.mono(14, .bold))
                    Text("Read them on the glasses: Apps → Documents. A line starting with \">>\" in your file becomes a jump point (long press while reading).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !errors.isEmpty {
                    Section("Couldn't add") {
                        ForEach(errors, id: \.self) { Text($0).foregroundStyle(.red) }
                    }
                }
                Section("[ON GLASSES] \(library.docs.count) FILES") {
                    ForEach(library.docs) { d in
                        VStack(alignment: .leading) {
                            Text(d.name)
                            Text("\(d.chars) characters · added \(d.added.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { idx in idx.map { library.docs[$0].id }.forEach(library.removeDoc) }
                }
            }
            .ghostList()
            .fileImporter(isPresented: $picking, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
                switch result {
                case let .success(urls): errors = library.importFiles(urls)
                case let .failure(e): errors = [e.localizedDescription]
                }
            }
    }
}

// MARK: ChatGPT

struct ChatsTab: View {
    @EnvironmentObject var library: Library

    var body: some View {
            List {
                NavigationLink { ConvoView(convoId: nil) } label: { Label("NEW CHAT", systemImage: "square.and.pencil") }
                    .font(Ghost.mono(14, .bold))
                Section("CONVERSATIONS · also on the glasses") {
                    ForEach(library.convos) { c in
                        NavigationLink { ConvoView(convoId: c.id) } label: {
                            VStack(alignment: .leading) {
                                Text(c.title).lineLimit(2)
                                Text(c.pending ? "ChatGPT is answering..." : c.updated.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { idx in idx.map { library.convos[$0].id }.forEach(library.removeConvo) }
                }
            }
            .ghostList()
    }
}

struct ConvoView: View {
    @EnvironmentObject var library: Library
    @State var convoId: String?
    @State private var draft = ""
    @State private var photos: [String] = []
    @State private var files: [ChatFile] = []
    @State private var pickingFiles = false
    @State private var fileError = ""
    @State private var picked: [PhotosPickerItem] = []
    @State private var camera = false
    @FocusState private var typing: Bool

    private var convo: Convo? { convoId.flatMap(library.convo) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if let c = convo {
                            ForEach(Array(c.turns.enumerated()), id: \.offset) { i, t in
                                MessageView(turn: t).id(i)
                            }
                            if c.pending { Text("ChatGPT is thinking...").foregroundStyle(.secondary).id("pending") }
                            if !c.error.isEmpty {
                                VStack(alignment: .leading) {
                                    Text(c.error).foregroundStyle(.red)
                                    Button("Try again") { library.retry(c.id) }
                                }.id("error")
                            }
                        } else {
                            Text("Ask anything. Add photos and ChatGPT does every task in them. The chat shows up on the glasses too (Apps → ChatGPT).")
                                .foregroundStyle(.secondary)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding()
                }
                .onChange(of: convo?.turns.count) { withAnimation { proxy.scrollTo("end") } }
                .onChange(of: convo?.pending) { withAnimation { proxy.scrollTo("end") } }
                .onAppear { proxy.scrollTo("end") }
            }
            Divider()
            composer
        }
        .background(GhostBackground(skull: 0.05))
        .font(Ghost.mono(14))
        .navigationTitle(convo?.title ?? "New chat")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $camera) {
            CameraPicker { image in
                if let jpeg = photoForChat(image), photos.count < 10 { photos.append(jpeg) }
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: DocumentsTab.types, allowsMultipleSelection: true) { result in
            fileError = ""
            if case let .success(urls) = result {
                for url in urls {
                    do { files.append(try ChatFile.read(url)) } catch { fileError = "\(url.lastPathComponent): \(error.localizedDescription)" }
                }
            }
        }
        .onChange(of: picked) {
            let items = picked
            picked = []
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data),
                       let jpeg = photoForChat(img), photos.count < 10 {
                        photos.append(jpeg)
                    }
                }
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if !files.isEmpty || !fileError.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text")
                                Text(f.name).lineLimit(1)
                                Button { files.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") }
                            }
                            .font(.caption)
                            .padding(6)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                        }
                        if !fileError.isEmpty { Text(fileError).font(.caption).foregroundStyle(.red) }
                    }
                }
            }
            if !photos.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(photos.enumerated()), id: \.offset) { i, p in
                            ZStack(alignment: .topTrailing) {
                                Thumb(base64: p).frame(width: 64, height: 64)
                                Button { photos.remove(at: i) } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black)
                                }
                            }
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                Button { camera = true } label: { Image(systemName: "camera") }
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) { Image(systemName: "photo") }
                Button { pickingFiles = true } label: { Image(systemName: "paperclip") }
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1 ... 6)
                    .padding(10)
                    .overlay(Rectangle().stroke(Ghost.sub, lineWidth: 1))
                    .focused($typing)
                Button {
                    convoId = library.send(draft, photos: photos, files: files, in: convoId)
                    draft = ""
                    photos = []
                    files = []
                } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .disabled((draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && photos.isEmpty && files.isEmpty) || convo?.pending == true)
            }
            .font(.title3)
        }
        .padding()
        .background(Color(hex: 0x080808).opacity(0.97))
    }
}

struct MessageView: View {
    let turn: Turn

    var body: some View {
        let you = turn.role == "user"
        VStack(alignment: .leading, spacing: 6) {
            GhostLabel(you ? "YOU" : "CHATGPT")
            if let fs = turn.files, !fs.isEmpty {
                ForEach(fs) { f in Label(f.name, systemImage: "doc.text").font(.caption).foregroundStyle(.secondary) }
            }
            if !turn.images.isEmpty {
                ScrollView(.horizontal) {
                    HStack { ForEach(Array(turn.images.enumerated()), id: \.offset) { _, p in Thumb(base64: p).frame(width: 90, height: 90) } }
                }
            }
            Text(markdown(turn.content)).textSelection(.enabled)
                .foregroundStyle(you ? Ghost.onHi : Ghost.text)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(you ? Ghost.hi : Ghost.panel.opacity(0.9))
                .overlay(Rectangle().stroke(you ? Ghost.hi : Ghost.line, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

struct Thumb: View {
    let base64: String
    var body: some View {
        if let data = Data(base64Encoded: base64), let img = UIImage(data: data) {
            Image(uiImage: img).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            RoundedRectangle(cornerRadius: 8).fill(.gray)
        }
    }
}

/// The iPhone camera (one photo per opening; open it again for the next one).
struct CameraPicker: UIViewControllerRepresentable {
    let onPhoto: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onPhoto(img) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) { parent.dismiss() }
    }
}
