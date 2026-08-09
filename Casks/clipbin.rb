cask "clipbin" do
  version "1.0"
  # `ZIP=1 ./build.sh` prints this for the zip it just packaged.
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/labs-conceptmates/clipbin/releases/download/v#{version}/Clipbin-#{version}.zip"
  name "Clipbin"
  desc "Menu-bar clipboard manager"
  homepage "https://github.com/labs-conceptmates/clipbin"

  depends_on macos: ">= :sonoma"

  app "Clipbin.app"

  # History lives under Application Support and is wiped at launch anyway; the Vault and the
  # defaults are the parts that would otherwise outlive an uninstall.
  zap trash: [
    "~/Library/Application Support/Clipbin",
    "~/Library/Preferences/com.conceptmatelabs.clipbin.plist",
    "~/Library/Caches/com.conceptmatelabs.clipbin",
  ]
end
