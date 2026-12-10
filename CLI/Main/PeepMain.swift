// The `peep` executable; the commands live in PeepCLIKit so tests can run them in-process.
import PeepCLIKit

@main
enum PeepMain {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if RexCommand.handles(arguments) {
            // `peep rex …` (M8): its own command; see `RexCommand`.
            await RexCommand.main(Array(arguments.dropFirst()))
        } else {
            await PeepCommand.main()
        }
    }
}
