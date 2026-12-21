// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Foundation

enum ShellCompletion: String, CaseIterable {
    case bash, zsh, fish

    var script: String {
        let commands = CLICommand.allCases
        let modes = LockScreenMode.allCases.map(\.rawValue).joined(separator: " ")
        let shells = Self.allCases.map(\.rawValue).joined(separator: " ")
        let skillActions = SkillAction.allCases.map(\.rawValue).joined(separator: " ")
        switch self {
        case .bash:
            let names = commands.map(\.rawValue).joined(separator: " ")
            return """
            _allpaper() {
                local current="${COMP_WORDS[COMP_CWORD]}" candidate
                local -a arguments
                COMPREPLY=()
                case "$COMP_CWORD:${COMP_WORDS[1]-}" in
                    1:*) arguments=(-W '\(names)') ;;
                    2:set) arguments=(-f) ;;
                    2:lock-screen) arguments=(-W '\(modes)') ;;
                    2:completions) arguments=(-W '\(shells)') ;;
                    2:skill) arguments=(-W '\(skillActions)') ;;
                    *) return ;;
                esac
                while IFS= read -r candidate; do
                    COMPREPLY+=("$candidate")
                done < <(compgen "${arguments[@]}" -- "$current")
            }
            complete -o filenames -F _allpaper allpaper
            """
        case .zsh:
            let entries = commands.map { command in
                let description = "\(command.rawValue):\(command.summary)"
                return "    '\(description.replacingOccurrences(of: "'", with: "'\\''"))'"
            }.joined(separator: "\n")
            return """
            #compdef allpaper

            local -a actions
            actions=(
            \(entries)
            )
            case $CURRENT in
                2) _describe 'command' actions ;;
                3)
                    case ${words[2]} in
                        set) _files ;;
                        lock-screen) compadd -- \(modes) ;;
                        completions) compadd -- \(shells) ;;
                        skill) compadd -- \(skillActions) ;;
                    esac
                    ;;
            esac
            """
        case .fish:
            let entries = commands.map { command in
                let name = command.rawValue
                let option: String
                if name.hasPrefix("--") {
                    option = "-l \(name.dropFirst(2))"
                } else if name.hasPrefix("-") {
                    option = "-s \(name.dropFirst())"
                } else {
                    option = "-a \(name)"
                }
                let description = command.summary.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "'", with: "\\'")
                return "complete -c allpaper -n __allpaper_after \(option) -d '\(description)'"
            }.joined(separator: "\n")
            return """
            function __allpaper_after
                set -l tokens (commandline -opc)
                set -e tokens[1]
                test (count $tokens) -eq (count $argv); and test "$tokens" = "$argv"
            end

            complete -c allpaper -f
            \(entries)
            complete -c allpaper -n '__allpaper_after set' -F
            complete -c allpaper -n '__allpaper_after lock-screen' -a '\(modes)'
            complete -c allpaper -n '__allpaper_after completions' -a '\(shells)'
            complete -c allpaper -n '__allpaper_after skill' -a '\(skillActions)'
            """
        }
    }
}
