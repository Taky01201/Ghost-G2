// The to-do list (0.26.0): on the lens (Apps → To-do: tap = done / not done, hold = add by voice), on the phone
// (To-do tab), and through Ghost (4 taps: "put milk on my to-do list"). Saved as todos.json in the app's files.
import Foundation

struct Todo: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var text: String
    var done = false
    var created = Date()
    var doneAt: Date?
}

@MainActor
final class Todos: ObservableObject {
    @Published private(set) var items: [Todo] = []
    /// The lens redraws when the list changes (also when it was changed on the phone).
    var onChange: () -> Void = {}

    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("todos.json")

    init() {
        if let data = try? Data(contentsOf: Self.file), let list = try? JSONDecoder().decode([Todo].self, from: data) {
            items = list
        }
    }

    /// Open items first (oldest first), then done ones (most recently done first).
    var sorted: [Todo] {
        items.filter { !$0.done } + items.filter(\.done).sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
    }

    func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        items.append(Todo(text: t))
        save()
    }

    func toggle(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle()
        items[i].doneAt = items[i].done ? Date() : nil
        save()
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    func clearDone() {
        items.removeAll(where: \.done)
        save()
    }

    /// Ghost's "mark X done": the open item whose text matches best.
    @discardableResult
    func complete(matching q: String) -> Bool {
        let q = q.lowercased().trimmingCharacters(in: .whitespaces)
        let open = items.filter { !$0.done }
        guard let hit = open.first(where: { $0.text.lowercased() == q })
                ?? open.first(where: { $0.text.lowercased().contains(q) })
                ?? open.first(where: { q.contains($0.text.lowercased()) }) else { return false }
        toggle(hit.id)
        return true
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: Self.file, options: .atomic) }
        onChange()
    }
}
