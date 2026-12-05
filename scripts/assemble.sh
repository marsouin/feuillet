# Assemble et signe Feuillet.app à partir des binaires compilés. Sourcé par build-app.sh et package.sh.
#
#   assemble_app <dossier des binaires> <chemin de l'app>
#   sign_app <chemin de l'app> <options codesign…>     ex. : sign_app build/Feuillet.app --sign -

assemble_app() {
  local bin="$1" app="$2"
  local ql="${app}/Contents/PlugIns/FeuilletQuickLook.appex"
  local version build
  version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Support/Info.plist)
  build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Support/Info.plist)

  rm -rf "${app}"
  mkdir -p "${app}/Contents/MacOS" "${app}/Contents/Resources" "${ql}/Contents/MacOS"
  cp "${bin}/Feuillet" "${app}/Contents/MacOS/Feuillet"
  cp Support/Info.plist "${app}/Contents/Info.plist"
  cp Support/AppIcon.icns "${app}/Contents/Resources/AppIcon.icns"
  # Traductions (français, anglais) : l'app et son extension Quick Look.
  cp -R Support/Localization/*.lproj "${app}/Contents/Resources/"

  # Extension Quick Look : même version que l'app.
  cp "${bin}/FeuilletQuickLook" "${ql}/Contents/MacOS/FeuilletQuickLook"
  cp Support/QuickLook/Info.plist "${ql}/Contents/Info.plist"
  mkdir -p "${ql}/Contents/Resources"
  cp -R Support/Localization/*.lproj "${ql}/Contents/Resources/"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${version}" -c "Set :CFBundleVersion ${build}" "${ql}/Contents/Info.plist"
}

sign_app() {
  local app="$1"
  shift
  # L'extension d'abord, avec son bac à sable ; l'app ensuite, dont la signature scelle celle de l'extension.
  codesign --force "$@" --entitlements Support/QuickLook/QuickLook.entitlements "${app}/Contents/PlugIns/FeuilletQuickLook.appex"
  codesign --force "$@" "${app}"
}
