// The Ghost OS phone app: Glasses (connection), Documents (files for the reader), ChatGPT (chat with the keyboard,
// photos from the camera or the library), Settings (OpenAI key + model).
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var glasses: Glasses

    var body: some View {
        TabView {
            RouteTab(nav: glasses.nav).tabItem { Label("Route", systemImage: "map") }   // Remote is in Settings now
            DocumentsTab().tabItem { Label("Documents", systemImage: "doc.text") }
            ChatsTab().tabItem { Label("ChatGPT", systemImage: "bubble.left.and.bubble.right") }
            TodoTab().tabItem { Label("To-do", systemImage: "checklist") }
            SettingsTab().tabItem { Label("Settings", systemImage: "gearshape") }   // Glasses is inside Settings now
        }
        .environmentObject(glasses.library)
        .environmentObject(glasses.todos)
        .environmentObject(glasses.computers)
        // Typing a prompt for the lens: opens by itself when the glasses ask for text (tap at the end of a Claude chat).
        .sheet(isPresented: Binding(get: { glasses.compose?.mode == .phone },
                                    set: { if !$0, glasses.compose?.mode == .phone { glasses.cancelCompose() } })) {
            ComposeSheet().environmentObject(glasses)
        }
    }
}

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
        NavigationStack {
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
            .navigationTitle("To-do")
        }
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

struct GlassesTab: View {
    @EnvironmentObject var glasses: Glasses
    @State private var text = "Hello from Ghost OS"
    /// Inside Settings (no own navigation).
    var embedded = false

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }

    private var content: some View {
            List {
                Section("Glasses") {
                    Text(glasses.status)
                    Button("Search for G2") { glasses.scan() }
                    ForEach(glasses.found) { device in
                        Button("Connect: \(device.name)") { glasses.connect(device) }
                    }
                    Button("Disconnect", role: .destructive) { glasses.disconnect() }
                }
                Section {
                    if glasses.released {
                        Button("Take glasses back") { glasses.takeGlassesBack() }
                    } else {
                        Button("Release glasses (for the Even app)") { glasses.releaseGlasses() }
                    }
                } header: {
                    Text("Even app")
                } footer: {
                    Text("Only one app can hold the glasses. Release them, then open the Even app. To come back: close the Even app (or disconnect there), then Take glasses back.")
                }
                Section("Lens") {
                    Button("Show Ghost on glasses") { glasses.lens.goHome() }
                    Toggle("iPhone notifications on the glasses", isOn: $glasses.notificationsOn)
                        .onChange(of: glasses.notificationsOn) { glasses.applyNotifications() }
                    Picker("Reading", selection: $glasses.readMode) {
                        Text("Pages").tag("page")
                        Text("Scroll").tag("scroll")
                    }
                    TextField("Text for the lens", text: $text)
                    Button("Show this text on glasses") { glasses.show(text) }
                    Text("Last gesture: \(glasses.lastGesture)")
                }
                Section("Log") {
                    ForEach(Array(glasses.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }
            }
            .navigationTitle("GhostProject \(ghostVersion)")
    }
}

// MARK: Documents

struct DocumentsTab: View {
    @EnvironmentObject var library: Library
    @State private var picking = false
    @State private var errors: [String] = []

    static let types: [UTType] = [.pdf, .plainText, .text] + [UTType(filenameExtension: "md"), UTType(filenameExtension: "markdown")].compactMap { $0 }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { picking = true } label: { Label("Add files (.pdf, .txt, .md)", systemImage: "plus") }
                    Text("Read them on the glasses: Apps → Documents. A line starting with \">>\" in your file becomes a jump point (long press while reading).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !errors.isEmpty {
                    Section("Couldn't add") {
                        ForEach(errors, id: \.self) { Text($0).foregroundStyle(.red) }
                    }
                }
                Section("On the glasses (\(library.docs.count))") {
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
            .navigationTitle("Documents")
            .fileImporter(isPresented: $picking, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
                switch result {
                case let .success(urls): errors = library.importFiles(urls)
                case let .failure(e): errors = [e.localizedDescription]
                }
            }
        }
    }
}

// MARK: ChatGPT

struct ChatsTab: View {
    @EnvironmentObject var library: Library

    var body: some View {
        NavigationStack {
            List {
                NavigationLink { ConvoView(convoId: nil) } label: { Label("New chat", systemImage: "square.and.pencil") }
                Section("Chats (newest first, also on the glasses)") {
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
            .navigationTitle("ChatGPT")
        }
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
                    .textFieldStyle(.roundedBorder)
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
    }
}

struct MessageView: View {
    let turn: Turn

    var body: some View {
        let you = turn.role == "user"
        VStack(alignment: .leading, spacing: 6) {
            Text(you ? "YOU" : "CHATGPT").font(.caption.bold()).foregroundStyle(.secondary)
            if let fs = turn.files, !fs.isEmpty {
                ForEach(fs) { f in Label(f.name, systemImage: "doc.text").font(.caption).foregroundStyle(.secondary) }
            }
            if !turn.images.isEmpty {
                ScrollView(.horizontal) {
                    HStack { ForEach(Array(turn.images.enumerated()), id: \.offset) { _, p in Thumb(base64: p).frame(width: 90, height: 90) } }
                }
            }
            Text(markdown(turn.content)).textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(you ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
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

// MARK: Settings

struct SettingsTab: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var computers: Computers
    @EnvironmentObject var glasses: Glasses
    @State private var key = ""
    @State private var check = ""
    @State private var pcAddress = ""
    @State private var pcCode = ""
    @State private var pairing = ""
    @State private var bkk = ""
    @State private var bkkNote = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink("Remote & lens preview") { RemoteTab().navigationTitle("Remote") }
                    NavigationLink("Glasses, lens & log") { GlassesTab(embedded: true) }
                }
                Section {
                    let ring = glasses.info
                    LabeledContent("Status", value: ring.ringConnected
                        ? "Connected" + (ring.ringBattery.map { ", \($0)%" } ?? ", battery ?")
                        : "Not connected")
                    Button(ring.ringConnected ? "Connect another ring" : "Connect ring") { glasses.scanRing() }
                        .disabled(!ring.connected)
                    ForEach(glasses.ringFound, id: \.name) { d in
                        Button { glasses.connectRing(d) } label: { Label(d.name, systemImage: "circle.circle") }
                    }
                    if !glasses.ringStatus.isEmpty { Text(glasses.ringStatus).font(.footnote) }
                } header: {
                    Text("R1 ring")
                } footer: {
                    Text("Connect the glasses first. The ring must not be connected to the Even app. After the first time Ghost reconnects it by itself.")
                }
                Section {
                    SecureField("BKK API key", text: $bkk)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save BKK key") {
                        Navigator.bkkKey = bkk.trimmingCharacters(in: .whitespacesAndNewlines)
                        bkkNote = Navigator.bkkKey.isEmpty ? "Key removed." : "Saved on this iPhone (Keychain)."
                    }
                    if !bkkNote.isEmpty { Text(bkkNote).font(.footnote) }
                } header: {
                    Text("BKK (Route)")
                } footer: {
                    Text("Your key from opendata.bkk.hu. It stays on this iPhone only. Used for metro / tram / bus and bike routes on the glasses (Apps → Route).")
                }
                Section {
                    ForEach(computers.list) { c in
                        VStack(alignment: .leading) {
                            Text(c.name)
                            Text(computers.online[c.id] == true ? "Connected" : (computers.lastError[c.id] ?? "Waiting..."))
                                .font(.caption)
                                .foregroundStyle(computers.online[c.id] == true ? .green : .secondary)
                            Text(c.address).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { idx in idx.map { computers.list[$0].id }.forEach(computers.remove) }
                    TextField("Tailscale address (100.x.y.z)", text: $pcAddress)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Pairing code from Ghost PC", text: $pcCode)
                        .keyboardType(.numberPad)
                    Button("Pair this computer") {
                        pairing = "Pairing..."
                        Task {
                            do {
                                try await computers.pair(address: pcAddress, code: pcCode)
                                pairing = "Paired."
                                pcAddress = ""
                                pcCode = ""
                            } catch {
                                pairing = error.localizedDescription
                            }
                        }
                    }
                    .disabled(pcAddress.isEmpty || pcCode.count < 6)
                    if !pairing.isEmpty { Text(pairing).font(.footnote) }
                } header: {
                    Text("Computers")
                } footer: {
                    Text("Open Ghost PC on the computer: it shows its Tailscale address and a 6-digit code. Tailscale must be on, on the computer and on this iPhone. On the glasses: Apps → PC.")
                }
                Section {
                    Picker("Voice language", selection: Binding(get: { SpeechInput.language }, set: { SpeechInput.language = $0; check = "" })) {
                        Text("English").tag("en-US")
                        Text("Magyar").tag("hu-HU")
                    }
                } header: {
                    Text("Voice")
                } footer: {
                    Text("Hold on the glasses (in a Claude chat) and speak; the iPhone turns it into text.")
                }
                Section {
                    SecureField("OpenAI API key (sk-...)", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save key") {
                        library.apiKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        check = library.apiKey.isEmpty ? "Key removed." : "Saved on this iPhone (Keychain)."
                    }
                    TextField("Model", text: $library.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Check key and model") {
                        check = "Checking..."
                        Task {
                            do {
                                try await OpenAI.check(key: library.apiKey, model: library.model)
                                check = "OK: OpenAI accepts the key and knows \(library.model)."
                            } catch {
                                check = error.localizedDescription
                            }
                        }
                    }
                    if !check.isEmpty { Text(check).font(.footnote) }
                } header: {
                    Text("ChatGPT")
                } footer: {
                    Text("The key stays on this iPhone only. ChatGPT is asked only when you press Send.")
                }
            }
            .navigationTitle("Settings")
            .onAppear { key = library.apiKey; bkk = Navigator.bkkKey }
        }
    }
}
