# wakeupjeff: shell function. Source from ~/.zshrc:
#   [[ -r <path>/wakeupjeff.zsh ]] && source <path>/wakeupjeff.zsh
typeset -g _WAKEUPJEFF_DIR="${${(%):-%x}:A:h}"

wakeupjeff() {
  "$_WAKEUPJEFF_DIR/bin/wakeupjeff" "$@"
}
