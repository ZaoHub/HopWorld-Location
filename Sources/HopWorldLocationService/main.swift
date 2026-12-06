import Foundation
import LocationCore

#if DEBUG
let args = CommandLine.arguments
let testDirectory = args.count == 3 && args[1] == "--fixture-state-directory"
    ? URL(fileURLWithPath: args[2], isDirectory: true) : nil
runLocationService(directory: testDirectory)
#else
runLocationService()
#endif
