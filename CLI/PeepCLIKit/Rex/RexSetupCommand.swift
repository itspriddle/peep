import ArgumentParser
import Foundation
import PeepCore

/// `peep rex setup`: gets Rex's clicks on Markdown paths opening in Peep panes (M8).
struct RexSetupCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup",
        abstract: "Open Markdown clicked in Rex in Peep panes.",
        discussion: """
            Turns on Peep's "\(RexClickRouting.settingName)" setting (Settings > Reading) and \
            checks that Peep is the default app for Markdown files, which Rex's clicks go to. \
            Prints what it did, and what's left to do. Run peep rex doctor to check everything \
            panes need.
            """
    )

    @Flag(help: "Print what setup would do without changing anything.")
    var dryRun = false

    func run() throws {
        let status = RexSetup.run(dryRun: dryRun, in: .live)
        if status != 0 {
            throw ExitCode(status)
        }
    }
}

/// What `peep rex setup` does, over a `RexToolEnvironment`.
enum RexSetup {
    /// Turns the setting on (unless `dryRun`), checks the default Markdown app, and prints a line
    /// for each. The exit status: nonzero only when the setting couldn't be saved.
    static func run(dryRun: Bool, in environment: RexToolEnvironment) -> Int32 {
        let print = environment.print
        let setting = "“\(RexClickRouting.settingName)” (Peep > Settings > Reading)"
        var status: Int32 = 0
        if environment.readClickSetting() == true {
            print("Already on: \(setting).")
        } else if dryRun {
            print("Would turn on \(setting).")
        } else if environment.writeClickSetting(true) {
            print("Turned on \(setting).")
        } else {
            print("Couldn’t turn on \(setting); turn it on in Settings.")
            status = ExitStatus.cannotCreate
        }
        let app = environment.defaultMarkdownApp()
        if app?.bundleIdentifier == PeepCommand.appBundleIdentifier {
            print("Peep is the default app for Markdown files.")
        } else {
            let current = app.map { " (it’s \($0.name))" } ?? ""
            print(
                "Peep isn’t the default app for Markdown files\(current), so Rex’s clicks don’t reach it. "
                    + "Make it the default in Peep > Settings > General.")
        }
        if dryRun {
            print("Nothing was changed (--dry-run).")
        }
        return status
    }
}
