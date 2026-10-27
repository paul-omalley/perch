import Foundation
import RemapperCore

// The `perch` tool: talks to the running Perch app (docs/cli-api-v2.md, docs/perch-automation.md). Entry only: the parser, help, rendering and
// the exit codes are in RemapperCore (Cli/), the connection is in Cli/Client.swift.
//   perch keep-awake on --minutes 30      perch focus-dim toggle      perch set scroll.direction natural
//   perch job list                        perch events                perch doctor        perch help exit-codes

setvbuf(stdout, nil, _IOLBF, 0)
let runner = CliRunner(env: RealCliEnvironment())
runner.stdout = { FileHandle.standardOutput.write(Data($0.utf8)) }
runner.stderr = { FileHandle.standardError.write(Data($0.utf8)) }
exit(runner.run(Array(CommandLine.arguments.dropFirst())))
