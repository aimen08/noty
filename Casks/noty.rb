cask "noty" do
  arch intel: "-intel"

  # The release workflow rewrites the version and both checksums on every release.
  version "1.10.0"
  sha256 arm:   "103984f5b70d0dae35907bcf721afbbd8decbc2cc1ec8afd83c35052af782206",
         intel: "afbb33dd2eaceb6c1a6aa0b4427875d9d513d709180b931544f56203606c1cf4"

  url "https://github.com/aimen08/noty/releases/download/v#{version}/Noty#{arch}.dmg"
  name "Noty"
  desc "Sticky notes that live at the edge of the screen"
  homepage "https://github.com/aimen08/noty"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sequoia

  app "Noty.app"

  zap trash: [
    "~/Library/Application Support/Noty",
    "~/Library/Caches/app.noty.Noty",
    "~/Library/HTTPStorages/app.noty.Noty",
    "~/Library/Preferences/app.noty.Noty.plist",
  ]
end
