cask "noty" do
  arch intel: "-intel"

  # The release workflow rewrites the version and both checksums on every release.
  version "1.10.2"
  sha256 arm:   "37e95be9ef495cd8b8397a2fe41d4a2cc00e2fd3864c971afc90e7df431719f4",
         intel: "38f8046fc73b8235b3a0d5efa19c2719b9a95412570df07a89ae90e7000fc686"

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
