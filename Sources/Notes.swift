import SwiftUI

struct NoteItem: Identifiable, Equatable { let id: String; let title: String; let modified: Date }

enum NotesState: Equatable { case idle, loading, ready, denied, failed }

/// Talks to Apple Notes through its scripting interface. Text travels as an argument, never as code.
enum NotesBridge {
    struct Failure: Error { let denied: Bool }

    static let listScript = """
    function run() {
      const app = Application('Notes'), seen = {}, out = [];
      for (const f of app.folders()) {
        if (f.name() === 'Recently Deleted') continue;
        const ids = f.notes.id(), names = f.notes.name(), dates = f.notes.modificationDate();
        ids.forEach((id, i) => { if (!seen[id]) { seen[id] = 1; out.push({ id: id, title: names[i] || 'Untitled', t: dates[i].getTime() / 1000 }); } });
      }
      return JSON.stringify(out.sort((a, b) => b.t - a.t).slice(0, 30));
    }
    """
    static let createScript = """
    on run argv
      tell application "Notes" to make new note at default folder of default account with properties {body:item 1 of argv}
      return ""
    end run
    """
    static let showScript = """
    on run argv
      tell application "Notes"
        show note id (item 1 of argv)
        activate
      end tell
    end run
    """

    static func run(_ script: String, js: Bool = false, _ args: [String] = []) async throws -> Data {
        try await withCheckedThrowingContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process(), out = Pipe(), err = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-l", js ? "JavaScript" : "AppleScript", "-e", script, "--"] + args
                p.standardOutput = out; p.standardError = err
                do { try p.run() } catch { return c.resume(throwing: Failure(denied: false)) }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                if p.terminationStatus == 0 { c.resume(returning: data) }
                else { NSLog("Notes: %@", problem); c.resume(throwing: Failure(denied: problem.contains("-1743"))) }
            }
        }
    }

    static func list() async throws -> [NoteItem] {
        struct Raw: Decodable { let id: String, title: String, t: Double }
        return try JSONDecoder().decode([Raw].self, from: await run(listScript, js: true))
            .map { NoteItem(id: $0.id, title: $0.title, modified: Date(timeIntervalSince1970: $0.t)) }
    }

    static func html(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { line in
            let safe = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            return "<div>\(safe.isEmpty ? "<br>" : safe)</div>"
        }.joined()
    }
}

extension CalendarModel {
    func loadNotes() {
        if demo { if notesState == .idle { notes = Demo.notes; notesState = .ready }; return }
        if notes.isEmpty { notesState = .loading }
        Task {
            do { let found = try await NotesBridge.list(); withAnimation(.smooth(duration: 0.35)) { notes = found; notesState = .ready } }
            catch { notes = []; notesState = (error as? NotesBridge.Failure)?.denied == true ? .denied : .failed }
        }
    }

    func saveNote() {
        let text = (drafts[.notes] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !saving else { return }
        if demo { notes.insert(NoteItem(id: UUID().uuidString, title: text, modified: Clock.now()), at: 0); drafts[.notes] = ""; composing = nil; return }
        saving = true
        saveFailed = false
        Task {
            do {
                _ = try await NotesBridge.run(NotesBridge.createScript, [NotesBridge.html(text)])
                drafts[.notes] = ""; composing = nil
                loadNotes()
            } catch { saveFailed = true }       // the draft stays put
            saving = false
        }
    }

    func open(_ note: NoteItem) {
        if demo { openedNote = note.id; return }
        Task { do { _ = try await NotesBridge.run(NotesBridge.showScript, [note.id]) } catch { NSSound.beep(); loadNotes() } }
    }
}
