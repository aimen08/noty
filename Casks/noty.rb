cask "noty" do
  arch intel: "-intel"

  # The release workflow rewrites the version and both checksums on every release.
  version "1.10.1"
  sha256 arm:   "ad273f21c5bcd91014659d4b16cf88cea7dfbb3e5792b00d5ecbcde4f260104e",
         intel: "885259777e9c8f2ebc1f69385062480b3d07f92accd427fa6fc6cfbb04d54b82"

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
