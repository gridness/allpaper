# Should Allpaper add an animated wallpaper marketplace

Researched December 19, 2026 against `gridness/allpaper` at commit `9ef04e8` and primary external sources. The repository and its git history contain no prior `docs/` or `research/` directory, so this note starts `docs/research/`.

## Verdict

Do not build a hosted wallpaper marketplace inside `Allpaper.app`, and do not scrape third-party wallpaper sites. Keep the Mac app offline, strictly local, and free of external dependencies.

Instead, solve wallpaper discovery outside the app binary in two steps that fit Allpaper's exact audience of Mac power users and developers on Apple Silicon.

1. **Bundle an agent skill first.** Ship `skills/allpaper/SKILL.md` in the repository and expose it via `allpaper --skill` or `allpaper skill print`. A user gives their existing coding agent a static image or prompt, the agent inspects the image and suggests a few quiet, loopable motions, the user picks or modifies one, the agent renders a muted, seamlessly looped HEVC or H.264 MP4 to a persistent folder, and the agent runs `allpaper set <path>` and `allpaper status`. Zero network code enters `Allpaper.app`. Zero legal hosting duties arise.
2. **Add a single PR-curated recipe monorepo second, only if demand shows up.** Store `RECIPE.md` instructions plus optional deterministic scripts or shaders in a separate repository with subfolders, reviewed via pull requests and run by the user's coding agent, never auto-executed by Allpaper. Share recipes for procedural loops or edits applied to a user's own photo rather than gigabytes of copyrighted video clips.

For users who just want a ready-made clip with no agent, link to a few public-domain sources in `README.md` and keep `allpaper set` plus Finder selection as the import path. Skip official stock APIs inside the app, because almost every usable one requires either a secret key you cannot safely ship in MPL-2.0 source, a backend proxy you must maintain, or attribution and anti-caching rules that clash with a local, quiet utility.

## Comparison matrix

| Option | Legal risk | Direct infra cost | Maintenance burden | Animated wallpaper quality | Fit with Allpaper |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Stay strictly local | None beyond local software | $0/mo | None | Depends on user | Exact match |
| Curated links in docs | Very low | $0/mo | Low, fix dead links | Mixed | High |
| Option F, bundled agent skill | Low, user owns input and output | $0/mo for Allpaper, user pays own LLM or optional BYOK | Low, update prompt and encoding flags | High for subtle personal loops and procedural art | Highest for discovery |
| Option E, curated `RECIPE.md` monorepo | Low for procedural or BYO-image recipes | $0/mo on GitHub | Medium, PR review and security checks | Medium to high, depends on script or generator | High if kept decoupled |
| Option E, auto-indexed GitHub topic repos | Low copyright, high user security exposure | $0/mo to small indexer host | Medium, spam and abuse | Highly variable | Medium, riskier trust boundary |
| Option D, BYO manifest JSON or metadata repo | Low if strictly vetted CC0/PD links | $0/mo on GitHub | Medium, PR curation and link rot | Low to medium, small legal catalog | Medium |
| Option C, official stock and open APIs | Low if ToS followed | $0/mo for BYOK, low server cost if proxied | Medium to high, API changes and key limits | Low, stock b-roll rarely loops cleanly | Low, key and caching friction |
| Option B, scrape sites or Steam Workshop | High, ToS breach and DMCA repo takedown | $0/mo | High, broken parsers and WAF blocks | High volume, mostly anime and game clips | Very low, violates core principles |
| Option A, own hosted UGC marketplace | High, DMCA, EU DSA, US CSAM | $0.05 to $2.13/mo on R2 for storage, plus backend | Very high, moderation, ops, legal | High only after solving cold start | Very low, wrong product |

## Architecture boundary

Putting a marketplace inside `Allpaper.app` drags networking, a browser window, caching, parsing, keys, and legal liability into a 2,723-line menu bar tool. Keeping creation and discovery outside the binary preserves the existing trust boundary.

```text
In-app marketplace or scraper (avoid)
  Internet / untrusted MP4s / HTML
       |  (network, API keys, parsers, WAFs)
       v
  [ Allpaper.app, unsandboxed ]  ---> custom UI window, thumbnails, cache, DB
       |
       v
  [ AllpaperWallpaperExtension.appex, sandboxed ]  ---> AVFoundation / ImageIO


Decoupled skill and recipe repo (recommended)
  User photo / prompt / curated RECIPE.md (GitHub PR-reviewed repo)
       |  (user reviews diff, runs in their own coding agent)
       v
  Coding agent + local script or optional BYOK video API
       |  (writes muted, seamless HEVC/H.264 MP4 to ~/Pictures/Allpaper/)
       v
  `allpaper set <path>`  --->  [ Allpaper.app, offline ]  --->  extension
```

## Repo context and technical fit

Allpaper is small by design. The entire `Sources/` tree totals 2,723 lines across 17 files, with 0 external runtime dependencies in `Package.swift`. `AllpaperApp` targets macOS 13 and later on Apple Silicon, ships under MPL-2.0 in `LICENSE`, and runs as a background accessory utility with `LSUIElement = true` in `Info.plist` and `.accessory` activation policy in `Sources/AllpaperApp/AllpaperApp.swift`.

### Formats and playback limits

`Sources/AllpaperApp/Media.swift` and `Sources/AllpaperApp/NativeWallpaperFiles.swift` accept only three lowercase extensions: `gif`, `mp4`, and `mov`. There is no WebKit view, no HTML or WebGL renderer, no shader runtime, and no `webm`, `mkv`, `avi`, or `webp` support.

Videos play muted through `AVQueuePlayer` and `AVPlayerLooper` in `Sources/AllpaperApp/LoopingVideo.swift`. `Media.swift` line 21 passes `AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue`, which explicitly blocks external references inside MP4 and MOV containers. The file states in a comment on line 11 that only a user-selected, readable local media file may reach a decoder.

`Sources/AllpaperApp/GIFPlayback.swift` enforces strict bounds on GIFs: 128 MiB file size, 10,000 frames, and 16,777,216 pixels per frame, with a 64 MiB `NSCache` frame budget. `Media.swift` enforces no file size cap on MP4 or MOV files.

In desktop mode, Allpaper reads the chosen file in place, so moving or deleting a temporary file breaks playback on next launch. With lock-screen playback enabled on macOS 26 or 27, `Sources/AllpaperApp/LockScreenWallpaper.swift` copies the full file into `~/Library/Application Support/com.gridness.allpaper/NativeWallpaper/<UUID>/wallpaper.<ext>`.

### Codecs and the 0.20 W power budget

`PRODUCT.md` and `README.md` measure Allpaper against a 0.20 W paired whole-Mac power budget on battery. Keeping playback under that limit depends on fixed-function hardware decoding on Apple Silicon.

According to Apple's AVFoundation documentation for [AVVideoCodecType](https://developer.apple.com/documentation/avfoundation/avvideocodectype), H.264 and HEVC are native first-class codecs with hardware decoding across every Apple Silicon Mac. Apple added hardware AV1 decode starting with the M3 media engine in October 2023, per the [Apple Newsroom M3 announcement](https://www.apple.com/newsroom/2023/10/apple-unveils-m3-m3-pro-and-m3-max-the-most-advanced-chips-for-a-personal-computer/). M1 and M2 Macs lack hardware AV1 decode.

AVFoundation's `AVPlayer` and `AVURLAsset` do not natively demux WebM containers or decode VP9 for standalone local files, even though Safari plays WebM inside WebKit. Supporting extra containers in AVFoundation requires building a custom [MediaExtension](https://developer.apple.com/documentation/mediaextension) format reader, which still would not give M1 or M2 hardware VP9 or AV1 decode and would break the zero-dependency, low-power design. Any external catalog that serves WebM, VP9, Ogg Theora, or AV1 would either fail `isPlayable` checks or blow past the 0.20 W budget through software decode or transcoding.

### Entitlements, signing, and distribution

`scripts/build_app.py` compiles a CLI-only build with no Xcode project and ad-hoc signs the bundle with `codesign --sign -`. There is no Apple Developer certificate and no Mac App Store build. Users install via `brew install --cask gridness/oosama/allpaper` or download `Allpaper_<version>_arm64.dmg` from [GitHub Releases](https://github.com/gridness/allpaper/releases), then clear quarantine with `xattr -dr com.apple.quarantine /Applications/Allpaper.app`. `.github/workflows/release.yml` automatically updates `gridness/homebrew-oosama` on tagged releases.

Allpaper also cannot enter the Mac App Store as written. `Sources/AllpaperWallpaperExtension/WallpaperExtension.swift` dynamically opens `/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit` and talks to `WallpaperAgent` over the private `WallpaperExtensionXPCProtocol`.

One security detail matters a lot for marketplaces. `AllpaperApp` is **not** sandboxed. Only `AllpaperWallpaperExtension.appex` carries entitlements in `scripts/build_app.py`: `com.apple.security.app-sandbox = true` and a single read-only temporary exception for `/Library/Application Support/com.gridness.allpaper/NativeWallpaper/`. Neither binary has network client code. A grep across `Sources/`, `scripts/`, and `Info.plist` found zero references to `URLSession`, `CFNetwork`, `Network`, or `WKWebView`. Pulling untrusted remote media or scraping HTML inside an unsandboxed app widens the attack surface sharply, directly against the OWASP ASVS checks already annotated in `Media.swift`, `GIFPlayback.swift`, `build_app.py`, and `NativeWallpaperStore.swift`.

### Product identity and Aerial history

`PRODUCT.md` defines Allpaper as local-only, native and quiet, with equal menu bar and CLI controls. `DESIGN.md` states that Allpaper has no Dock icon, no settings window, and no custom UI stylesheets. It uses only five `NSMenu` items, `NSOpenPanel`, and `NSAlert`. Both documents explicitly reject loud RGB gamer and Wallpaper Engine aesthetics.

`Sources/AllpaperApp/AerialSelection.swift` manages `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist` to swap in `com.gridness.allpaper.wallpaper` and restore prior choices, including `com.apple.wallpaper.choice.aerials`. `LockScreenWallpaper.swift` retains `LegacyAerialStore` only to clean up wallpapers installed by Allpaper 0.2, which previously wrote to `~/Library/Application Support/com.apple.wallpaper/aerials/manifest/entries.json`. Allpaper does not fetch or browse Apple Aerials.

## Option A, own hosted marketplace

Running a hosted marketplace where users upload animated wallpapers sounds like a bandwidth problem. In late 2026 it is not. It is a legal, moderation, and supply problem.

### Legal and compliance obligations

**US DMCA safe harbor.** Under [17 U.S.C. § 512](https://www.law.cornell.edu/uscode/text/17/512), a host storing user-uploaded files escapes monetary liability for copyright infringement only if it meets every statutory condition. You must register a designated agent online with the US Copyright Office and publish matching contact details on your site. The filing fee is $6 per designation, amendment, or renewal per the [Copyright Office fee schedule](https://www.copyright.gov/about/fees.html), and registration expires every three years under 37 CFR § 201.38. You must also run a notice-and-takedown workflow, handle counter-notices with the 10 to 14 business day restoration window under § 512(g), adopt and reasonably enforce a repeat-infringer termination policy under § 512(i), and avoid having actual or apparent knowledge of infringing files. For a paid marketplace, § 512(c)(1)(B) adds another trap: you lose safe harbor if you receive a financial benefit directly attributable to infringing activity while having the right and ability to control it. Taking a transaction cut while curating uploads puts you squarely in that debate.

**EU Digital Services Act.** Regulation (EU) 2022/2065, indexed at [EUR-Lex](https://eur-lex.europa.eu/eli/reg/2022/2065/oj), splits obligations across intermediary services, hosting services, and online platforms. A micro or small enterprise under Commission Recommendation 2003/361/EC has fewer than 50 staff and annual turnover or balance sheet total of 10 million EUR or less. That threshold gives real exemptions, just not enough to dodge compliance:

- **Exempt for micro and small firms.** Annual moderation transparency reports under Article 15(2), most online-platform obligations in Chapter III Section 3 under Article 19 such as internal complaint systems and trusted flaggers, and marketplace trader traceability rules in Section 4 under Article 29. Even with Article 19, Article 24(3) still lets regulators request your average monthly active EU recipients.
- **Still required for every hosting service, with no size exemption.** Single points of contact for authorities and users under Articles 11 and 12, clear terms and content-moderation disclosures under Article 14, an electronic notice-and-action channel for illegal content under Article 16, and a clear, specific statement of reasons sent to every user whose content you remove or restrict under Article 17. If you operate outside the EU and offer the marketplace to EU users, Article 13 also requires designating a written legal representative inside an EU Member State, and Article 13(3) allows holding that representative liable for non-compliance.

**US CSAM reporting.** Under [18 U.S.C. § 2258A](https://www.law.cornell.edu/uscode/text/18/2258A), any electronic communication or remote computing service provider hosting public user uploads that gains actual knowledge of apparent CSAM must report it to the NCMEC CyberTipline as soon as reasonably possible. Subsection (f) does not force proactive monitoring, yet if someone uploads abuse material and a user reports it, you cannot just delete it and walk away. Under § 2258A(h), as amended by the REPORT Act, submitting a report obligates you to preserve the reported contents and reasonably accessible commingled files for **1 year**, up from the earlier 90 days. Under § 2258A(e), knowingly and willfully failing to report carries a fine of up to $600,000 for an initial violation and $850,000 for a subsequent violation for providers with fewer than 100 million monthly active users, rising to $850,000 and $1,000,000 at 100 million or more.

**Copyright reality and moderation.** Animated wallpaper communities overwhelmingly trade in loops clipped from anime, video games, films, and paid illustrations. You either reject those uploads and stay tiny, or allow them and live under constant takedown risk. You also have to moderate NSFW content, spam, stolen art, and malformed video or GIF files that attempt decoder bugs.

### Hosting, storage, and egress economics

Raw object storage and egress are cheap enough to ignore compared to moderation. Here are the verified December 2026 rates:

- **Cloudflare R2.** Per [Cloudflare R2 pricing](https://developers.cloudflare.com/r2/pricing/), Standard storage is rising from $0.015 to $0.0185 per GB-month on January 1, 2027 for new pay-as-you-go subscriptions, and on March 15, 2027 for existing ones. The monthly free tier covers 10 GB-month storage, 1 million Class A write operations, and 10 million Class B read operations. Overages cost $4.50 per million Class A and $0.36 per million Class B. Egress is $0.
- **Cloudflare video serving terms.** Cloudflare removed the old umbrella Section 2.8 from its Self-Serve Subscription Agreement and moved it into its [Service-Specific Terms](https://www.cloudflare.com/service-specific-terms-application-services/) under Content Delivery Network. Non-Enterprise accounts must use a dedicated Cloudflare paid product such as the Developer Platform, which includes R2, Images, or Stream to serve video or a disproportionate share of large files through the CDN. Serving wallpapers from R2 complies. Putting Backblaze B2 behind free Cloudflare CDN purely to stream or serve bulk video risks violating that CDN clause even though Backblaze participates in the Bandwidth Alliance.
- **Backblaze B2.** Per [Backblaze B2 pricing](https://www.backblaze.com/cloud-storage/pricing), pay-as-you-go storage is $6.95 per TB-month, or $0.00695 per GB-month, with the first 10 GB free. Direct egress is free up to 3x average monthly stored volume, then $0.01 per GB. Class A, B, and C API calls are free. Class D calls cost $0.004 per 10,000 after 2,500 free per day.
- **AWS S3 and CloudFront.** S3 Standard in US East costs $0.023 per GB-month for the first 50 TB per [AWS S3 pricing](https://aws.amazon.com/s3/pricing/). Transfers from S3 to CloudFront are free. CloudFront's always-free tier covers 1 TB of data transfer out and 10 million HTTP/HTTPS requests per month, then pay-as-you-go egress in North America and Europe starts at $0.085 per GB per [AWS CloudFront pricing](https://aws.amazon.com/cloudfront/pricing/).
- **GitHub Releases and Git LFS.** Per [About releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases) and [About large files on GitHub](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github), each release supports up to 1,000 assets, each asset must be under 2 GiB on Free and Pro, and GitHub states no hard limit on total release size or release bandwidth. However, Section 9 of the [GitHub Acceptable Use Policies](https://docs.github.com/en/site-policy/acceptable-use-policies/github-acceptable-use-policies) lets GitHub suspend accounts, throttle file hosting, or delete repositories after notice if usage is significantly excessive compared to similar users. Using Releases as a general UGC wallpaper CDN is fragile and risks taking down `gridness/allpaper` with it. Git LFS uses metered billing per [About storage and bandwidth usage](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-storage-and-bandwidth-usage): Free and Pro include 10 GiB storage and 10 GiB bandwidth per month, with overages at $0.07 per GiB-month storage and $0.0875 per GiB bandwidth.

The table below estimates monthly raw storage and full-file download cost using decimal gigabytes and an average 25 MB 4K HEVC MP4 loop. It excludes thumbnail preview bandwidth, Class A upload operations, server-side transcoding, database, search, auth, CSAM scanning, and your time. R2 reflects the January 1, 2027 rate of $0.0185 per GB-month. AWS applies the 1,000 GB conservative CloudFront free tier and US/EU rates.

| Catalog size | Monthly downloads | Monthly egress | Cloudflare R2 | Backblaze B2 direct | AWS S3 + CloudFront | GitHub LFS Free/Pro |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 500 loops, 12.5 GB | 1,000 | 25 GB | $0.05 | $0.02 | $0.29 | $1.49 |
| 500 loops, 12.5 GB | 10,000 | 250 GB | $0.05 | $2.14 | $0.29 | $21.18 |
| 500 loops, 12.5 GB | 100,000 | 2,500 GB | $0.05 | $24.64 | $127.79 | $218.05 |
| 5,000 loops, 125 GB | 1,000 | 25 GB | $2.13 | $0.80 | $2.88 | $9.36 |
| 5,000 loops, 125 GB | 10,000 | 250 GB | $2.13 | $0.80 | $2.88 | $29.05 |
| 5,000 loops, 125 GB | 100,000 | 2,500 GB | $2.13 | $22.05 | $130.38 | $225.93 |

Backblaze B2 drops from $24.64 to $22.05 at 100,000 downloads when the catalog grows from 500 to 5,000 files because its 3x free egress allowance scales with stored volume. R2 stays at $2.13 even at 2.5 TB of monthly egress because 100,000 downloads is a tiny fraction of its 10 million free Class B reads. The real cost of a marketplace is never the R2 invoice. It is building the backend, transcoding uploads into hardware-decodable MP4s, handling abuse, and recruiting creators.

### Payments and monetization, if paid

A paid marketplace adds global tax, KYC, payouts, refunds, chargebacks, and a two-sided cold-start problem where creators will not upload without buyers and buyers will not browse an empty store. Current payment rail reality in December 2026 makes multi-vendor payouts worse:

- **Stripe Connect.** Per [Stripe Connect pricing](https://stripe.com/connect/pricing) and [Stripe pricing](https://stripe.com/pricing), standard domestic US card processing is 2.9% + $0.30. When your platform controls pricing and pays out connected accounts, Stripe adds $2.00 per monthly active connected account plus 0.25% + $0.25 per payout. On a $3 wallpaper sale to a seller who makes one sale that month, fees eat nearly the entire ticket. You also remain responsible for marketplace VAT and sales tax rules.
- **Paddle.** [Paddle pricing](https://www.paddle.com/pricing) is a flat 5% + $0.50 per transaction as Merchant of Record, covering global tax and compliance. However, under [Paddle's terms](https://www.paddle.com/legal/terms) and Acceptable Use Policy, Paddle prohibits digital marketplaces that let non-Paddle sellers sell to customers. It only works for first-party packs you own and sell directly.
- **Lemon Squeezy.** Per the banner on [Lemon Squeezy pricing](https://www.lemonsqueezy.com/pricing), Lemon Squeezy stopped accepting new sign-ups on November 16, 2026 and will shut down completely on March 31, 2027. Stripe replaced it with Stripe Managed Payments, priced at 3.5% on top of standard processing, roughly 6.4% + $0.30 for a domestic US card before international surcharges.
- **Allpaper positioning.** `PRODUCT.md` explicitly promises users animated wallpapers without subscriptions. Adding a storefront contradicts the brand and creates the DMCA § 512(c)(1)(B) financial-benefit risk above.

## Option B, scraping online sites and Steam Workshop

Parsing existing wallpaper websites avoids hosting binaries, yet trades hosting for ToS violations, copyright taint, constant breakage, and takedown risk aimed at Allpaper's own repository.

### Dedicated animated wallpaper sites

None of the four dedicated animated wallpaper sites checked expose a documented public API, and every one carries either clear technical blocks, anti-scraping rules, or messy copyright status.

- **MoeWalls.** [moewalls.com/robots.txt](https://moewalls.com/robots.txt) returns HTTP 200 and sets `Disallow: /download*`. Its [Terms of Service](https://moewalls.com/terms-of-service/) states that MoeWalls collects content from across the web like a search engine, leaves copyright with original owners, limits use strictly to personal non-commercial viewing, and forbids reproduction, copying, modification, or distribution without permission.
- **MyLiveWallpapers.** Sits behind `Sucuri/Cloudproxy`. On December 19, 2026, `https://mylivewallpapers.com/robots.txt` returned HTTP 502 with a Sucuri origin timeout page, and `https://mylivewallpapers.com/` returned HTTP 307. I did not attempt to bypass the firewall. Scraping a site that drops out behind a WAF guarantees broken user experience.
- **MotionBGs.** [motionbgs.com/robots.txt](https://motionbgs.com/robots.txt) returns HTTP 200 and sets `Disallow: /ajax/*`, `/admin/*`, and `/a2/*`. Its [DMCA page](https://motionbgs.com/page/dmca) states it publishes fan-made artworks for decorative purposes only and removes items on copyright notice. Its navigation categories center on major copyrighted anime, game, and superhero franchises. No public API or standalone Terms of Service link appeared on the homepage.
- **DesktopHut.** [desktophut.com/robots.txt](https://www.desktophut.com/robots.txt) returns HTTP 200 and disallows `/download/`, `/track-download/`, `/redirect/`, `/discover`, and `/random`. Its [Terms of Service](https://www.desktophut.com/page/terms-of-service) explicitly bans interfering with security, ads, or normal operation, including automated scraping or bulk downloading beyond normal personal use, and bans commercial redistribution.
- **Wallhaven.** Checked as a baseline because it does have a real public API at [wallhaven.cc/help/api](https://wallhaven.cc/help/api). The API returns only static JPEG and PNG images. It has no video, MP4, or GIF support. Its [robots.txt](https://wallhaven.cc/robots.txt) also includes `Content-Signal` directives.

### Steam Workshop and Wallpaper Engine

Wallpaper Engine, Steam App ID `431960`, owns the largest library of animated wallpapers, so developers always ask about tapping it. Three walls block that for Allpaper.

First, **platform and format mismatch.** Per the [Wallpaper Engine macOS help page](https://help.wallpaperengine.io/en/general/macos.html), Wallpaper Engine supports Windows and Android only, with no official macOS port. Its Workshop distributes four wallpaper types: proprietary `.pkg` scene packages, Chromium-based HTML/JS/WebGL web wallpapers, Windows executable applications, and looping video files that frequently use WebM or MP4. Allpaper can only play the plain MP4 or MOV subset, throwing away most of the catalog.

Second, **API and ownership barriers.** Legacy `ISteamRemoteStorage/GetPublishedFileDetails/v1/` returns a direct `file_url` only when an app uses legacy cloud files and allows it. Modern `ISteamUGC` Workshop apps return an empty `file_url` per the [Steam Workshop implementation guide](https://partner.steamgames.com/doc/features/workshop/implementation). Downloading items requires `steamcmd` and an authenticated Steam account that owns App ID `431960`. Wrapping `steamcmd` or prompting for Steam credentials inside a zero-dependency menu bar app is a non-starter.

Third, **license limits.** Under the [Steam Subscriber Agreement](https://store.steampowered.com/subscriber_agreement/), creators grant Valve a license to distribute Workshop Contributions for operating Steam and Workshop-enabled apps. Subscribers receive content as a subscription for personal, non-commercial use under Steam's restrictions, which bar copying, reverse engineering, or pulling Steam content into an unrelated competing client without permission.

### Legal, operational, and GitHub takedown risk

Scrapers break whenever a site changes a CSS class, adds a download token, or enables Cloudflare or Sucuri challenges. Worse, embedding scrapers for third-party sites full of unlicensed anime and game clips exposes `gridness/allpaper` itself. Under GitHub's [DMCA Takedown Policy](https://docs.github.com/en/site-policy/content-removal-policies/dmca-takedown-policy), a valid notice targeting specific files gives a maintainer roughly 1 business day to remove them, and a notice claiming the whole repository infringes causes GitHub to disable the entire repository immediately, with repeat-infringer account termination on the table. Because Allpaper's DMG downloads live on GitHub Releases and its Homebrew cask lives at `gridness/homebrew-oosama`, one bad takedown breaks installation for every user.

## Option C, official APIs and Apple Aerials

Official APIs fix scraping legality, then immediately run into the **embedded-key problem**. Allpaper is open-source under MPL-2.0 with no backend server. Any API key compiled into Swift binaries can be extracted in seconds and abused by strangers, burning or revoking the quota for all Allpaper users. You must either run and pay for a proxy server, or make every user sign up for their own BYOK key, which kills zero-config simplicity.

Even ignoring keys, the individual APIs fit poorly.

- **Tenor API.** Dead. On January 13, 2026 Google stopped accepting new API clients, and on **June 30, 2026** Google shut down the Tenor API completely and terminated external API agreements, per [Google's Tenor API discontinuation notice](https://support.google.com/tenor/answer/10455265) and [developers.google.com/tenor](https://developers.google.com/tenor). Only Google's own products and Tenor.com remain.
- **GIPHY API.** Per [developers.giphy.com/docs/api](https://developers.giphy.com/docs/api/), beta keys cap at 100 requests per hour and require an approval step for production keys. GIPHY mandates visible "Powered By GIPHY" attribution marks, and forbids caching responses, storing local copies of media, stripping query parameters, or unauthorized proxying. Allpaper requires local files to play. Even if allowed, GIPHY's catalog is mostly low-resolution reaction GIFs, not quiet 4K desktop loops.
- **Pexels Video API.** Free for personal and commercial use, with default limits of 200 requests per hour and 20,000 per month. API integrations must attribute Pexels and the creator prominently, cannot replicate Pexels' core functionality as a standalone stock or wallpaper browser, and require a private API key. Note that `https://www.pexels.com/api/` returned an HTTP 403 Cloudflare challenge to direct `curl`, so exact current page wording could not be verified directly; this relies on indexed Pexels documentation snippets.
- **Pixabay Video API.** Verified on [pixabay.com/api/docs](https://pixabay.com/api/docs/). Free license and 100 requests per 60 seconds, yet Pixabay explicitly requires caching API requests for 24 hours, forbids systematic mass downloads, and forbids permanent hotlinking of media URLs in an app. It also requires an API key.
- **Unsplash.** Photos and vector illustrations only, per [unsplash.com/documentation](https://unsplash.com/documentation). No video support.
- **NASA Image and Video Library.** `https://images-api.nasa.gov/search` returned HTTP 200 with **no API key** during testing. Most NASA-created media is US public domain, subject to insignia and third-party exceptions in [NASA's media guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/). It provides real MP4 and MOV downloads, yet almost everything is rocket launches, press briefings, or long unlooped mission footage rather than seamless wallpaper loops.
- **Wikimedia Commons.** No API key needed for basic reads via [MediaWiki's Action API](https://www.mediawiki.org/wiki/API:Main_page), with a descriptive `User-Agent` required. However, [Commons:File types](https://commons.wikimedia.org/wiki/Commons:File_types) prohibits patent-encumbered MP4 and H.264 video uploads. Commons video is WebM with VP8, VP9, or AV1, plus Ogg Theora `.ogv` and legacy MPEG-1/2. Allpaper rejects all of those in `Media.swift`.
- **Internet Archive.** Public search and metadata APIs at [archive.org/developers](https://archive.org/developers/) need no key for reads and expose `licenseurl` filtering plus MP4 derivatives for `mediatype:movies`. Rate limits return HTTP 429 or 503. Like NASA, the catalog is archival film and home video, not curated seamless loops.
- **Mixkit, Coverr, and Videezy.** [Mixkit](https://mixkit.co/license/) and [Videezy](https://www.videezy.com/terms) are web catalogs aimed at manual downloads, with no open developer API for bulk ingestion and standard anti-redistribution limits. [Coverr](https://coverr.co/developers) offers a developer API for stock and AI video, while its terms prohibit automated scraping of the site. None avoid the stock b-roll problem: camera pans and cuts jump violently when looped on a desktop.
- **Apple Aerials.** macOS already downloads and displays Apple's official Aerials natively in System Settings via `com.apple.wallpaper/aerials/manifest/entries.json`. Under [Apple's macOS Software License Agreements](https://www.apple.com/legal/sla/), title and IP to displayed content stay with the owner, and Apple restricts extracting or distributing built-in Digital Materials on a standalone basis outside their intended use as part of macOS. [JohnCoates/Aerial](https://github.com/JohnCoates/Aerial) handles this by staying MIT-licensed for code only, never mirroring or hosting Apple's video files, and fetching Apple's manifests directly from Apple's CDN. Rebuilding an Aerial picker inside Allpaper duplicates macOS System Settings and adds risk for zero new content.

## Option D, comparable apps and lightweight middle grounds

Every comparable desktop wallpaper app avoids running its own full UGC marketplace inside the binary.

- **Lively Wallpaper.** Now hosted at [lively-community/lively](https://github.com/lively-community/lively), formerly `rocksdanister/lively`, with over 20,500 stars under GPL-3.0. It ships a small set of built-in wallpapers, lets users drag in local files or paste web and Shadertoy URLs into Chromium/WebView2, and keeps a separate `lively-ml-models` repo for optional ML weights. Community sharing happens externally on `r/LivelyWallpaper` and GitHub Discussions, not in a hosted store inside the app.
- **Hidamari.** Hosted at [jeffshee/hidamari](https://github.com/jeffshee/hidamari) with 2,171 stars. It plays local videos from a folder, renders webpages, and streams pasted URLs through `yt-dlp`. No built-in marketplace.
- **Plash.** Sindre Sorhus's macOS app at [sindresorhus/Plash](https://github.com/sindresorhus/Plash) renders any website URL or local folder in WebKit. No marketplace. Notably, Sorhus took Plash closed-source because maintenance outweighed contributions and App Store clones copied it.
- **Aerial.** [JohnCoates/Aerial](https://github.com/JohnCoates/Aerial) reads Apple's manifest JSONs and lets users add local `.mov` and `.mp4` folders via `customvideos.json`. No third-party marketplace.
- **Variety.** [varietywalls/variety](https://github.com/varietywalls/variety) uses pluggable Python downloader scripts for static image sources such as Unsplash, Wallhaven, Bing, Reddit, NASA APOD, and Flickr. Its issue tracker history shows the ongoing tax of that model: upstream APIs change keys, limits, or rules and break plugins one by one.
- **Raycast Extensions and Obsidian Releases.** Two strong non-wallpaper benchmarks show how developer tools run curated catalogs without hosting user media binaries. [raycast/extensions](https://github.com/raycast/extensions) is a single monorepo with one subfolder per extension under `extensions/`, gated by CI linting and human FIFO pull-request review. [obsidianmd/obsidian-releases](https://github.com/obsidianmd/obsidian-releases) keeps a metadata-only `community-plugins.json` file that points to each author's external GitHub repository, checked by automated manifest validation plus human security review.
- **KDE Get Hot New Stuff.** [KNewStuff](https://api.kde.org/frameworks/knewstuff/html/index.html) delegates storage, uploads, and moderation to an external Open Collaboration Services provider like `store.kde.org`, which only works because KDE already runs that multi-app platform.

Two zero-backend middle grounds exist for Allpaper. A **curated links page** in `README.md` or a small doc costs nothing and stays offline. A **BYO manifest JSON** pointing to direct MP4 URLs avoids scraping, yet only works if someone hosts legal MP4s somewhere reliable, such as NASA links, Internet Archive items, or a user's own bucket, and still requires adding networking and download verification to `Allpaper.app`.

## Option E, GitHub repos with agent `RECIPE.md` files

Instead of hosting 25 MB to 100 MB video files, a community can share tiny text and code recipes that produce an animated wallpaper on the user's Mac.

### How Herdr discovers and installs plugins

[herdrdev/herdr](https://github.com/herdrdev/herdr) has 55,880 stars and splits extensions into two mechanisms, verified against the installed `herdr` CLI, its local plugin directory, and [herdr.dev/docs/plugins](https://herdr.dev/docs/plugins/).

First, **built-in agent integrations** run via `herdr integration install <target>` across 18 supported targets including `claude`, `codex`, `cursor`, `opencode`, `copilot`, and `antigravity-cli`. Separately, `herdr --skill` prints a full `SKILL.md` document to stdout with YAML frontmatter so any agent can learn the CLI directly from the installed binary.

Second, **community plugins** are ordinary public GitHub repositories containing a `herdr-plugin.toml` manifest at the root or in subdirectories. Herdr's marketplace automatically indexes public GitHub repositories tagged with the topic `herdr-plugin`. Users install a plugin with `herdr plugin install owner/repo[/subdir]`, supporting `--ref <REF>` to pin a revision and `-y` or `--yes` to skip confirmation. Locally, `~/.config/herdr/plugins/` separates `github/` shallow clones, `github-installations/` staging checkouts with `.in-use` markers, `.locks/` files, and per-plugin `config/` folders. A manifest declares `id`, `name`, `version`, `min_herdr_version`, `description`, `platforms`, and event commands such as `command = ["python3", "random_sound.py"]`.

Herdr is blunt about trust on its plugins page: a plugin is ordinary code running as your user, and automated topic indexing does not audit code, so users must inspect repositories before installing and pin `--ref` when they want stability.

Compare that layout with three close relatives:

- **Raycast Extensions** uses one PR-reviewed monorepo with `extensions/<name>/` subfolders, giving one review gate and fast single-repo browsing.
- **Homebrew taps** rely on a `homebrew-` repo prefix shorthand per [docs.brew.sh/Taps](https://docs.brew.sh/Taps), letting users opt in explicitly to `brew tap user/repo` with zero central auto-index.
- **Claude Code plugin marketplaces** use a `.claude-plugin/marketplace.json` file inside a GitHub repo per [code.claude.com/docs/en/plugin-marketplaces](https://code.claude.com/docs/en/plugin-marketplaces), added explicitly via `/plugin marketplace add owner/repo`.

### GitHub API and hosting limits

If you host recipes on GitHub, four platform limits from GitHub's official docs shape the design:

- **REST API rate limits.** Unauthenticated calls cap at 60 requests per hour per IP; standard authenticated calls cap at 5,000 per hour, per [GitHub REST rate limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api).
- **Search API rate limits.** Unauthenticated repository topic searches cap at 10 requests per minute, authenticated at 30 per minute, and code search requires authentication and caps at 10 per minute, per [GitHub Search API](https://docs.github.com/en/rest/search/search).
- **Raw content.** `raw.githubusercontent.com` enforces separate unauthenticated IP rate limits against scraping and heavy polling, so fetching hundreds of individual `RECIPE.md` files on every launch will trigger HTTP 429 errors.
- **Repository and file sizes.** Per [About large files on GitHub](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github), browser uploads cap at 25 MiB, Git warns at 50 MiB, Git hard-blocks files over 100 MiB, and GitHub recommends keeping repositories under 1 GB to 5 GB.

Tiny preview assets fit comfortably inside a monorepo if capped strictly. If 1,000 recipe folders each include a 200 KB static WebP thumbnail and a 500 KB short preview clip, the entire repo sits around 700 MB. If contributors commit 25 MB 4K MP4s, 200 recipes blow past 5 GB immediately.

### Monorepo vs topic discovery vs CI pre-rendering

- **Single PR-curated monorepo.** Best default. One shallow clone or one generated `index.json` fetches the entire catalog in one request, avoiding the 60/hr API cap. Every change passes CI checks and a human diff review before anyone sees it. Spam, malicious prompts, and copyrighted artwork stop at the PR gate.
- **Arbitrary GitHub topic discovery.** Copies Herdr's `herdr-plugin` model. Zero PR bottleneck, yet invites spam, prompt injection, dead links, and API rate-limit pain unless you also run a backend indexer job that caches a JSON feed.
- **Explicit `owner/repo` shorthand.** Like Homebrew taps, a user names a repo they already trust, optionally pinned to a commit SHA. Great escape hatch for private or niche recipe packs with zero central index.
- **Pre-rendering in CI.** Attractive for deterministic procedural scripts, because CI can generate tiny preview thumbnails and publish full MP4s as release assets or on a tiny R2 bucket for users without an agent. Do **not** run LLM-interpreted `RECIPE.md` prompts inside GitHub Actions with write tokens, and watch GitHub Actions' CDN ban.

### `RECIPE.md` vs deterministic code vs pre-rendered media

| Dimension | `RECIPE.md` run by agent | Deterministic script or shader | Pre-rendered MP4 or MOV |
| :--- | :--- | :--- | :--- |
| Security on user Mac | Prompt injection and arbitrary code execution | Arbitrary code execution unless sandboxed | Safest, local decode only |
| Reproducibility | Low to medium, varies by model and run | Exact for a given seed and resolution | Exact |
| Latency to first frame | 30 seconds to several minutes | Seconds to ~1 minute render | Instant after download |
| User compute or token cost | LLM tokens, plus optional video API | CPU/GPU seconds, $0 API cost | Bandwidth only |
| Adapts to user's own photo | Yes, strong | Only if parameterized for an input image | No |
| Hosting size | 2 KB to 20 KB text | 2 KB to 100 KB code | 10 MB to 100 MB video |

### Security, copyright, and who runs it

**Security is the sharpest risk.** Executing an untrusted `RECIPE.md` inside a coding agent is prompt injection and arbitrary code execution with access to the user's shell, SSH keys, and files. Compare that with `Allpaper.app` decoding a local MP4 through `AVFoundation` with `AVAssetReferenceRestrictions.forbidAll`. Any recipe ecosystem must enforce strict rules: never auto-run on browse or download, keep the default index PR-reviewed, support commit SHA pinning, show the recipe diff before running, and prefer deterministic, readable scripts over opaque shell pipelines or `curl | sh`.

**Copyright depends on the input.** Three categories behave differently:

1. **Purely procedural recipes.** Generative waves, gradients, rain, shaders, starfields, or paper-grain motion. Cleanest copyright posture, easy to license under MIT or CC0.
2. **Apply-to-your-own-image recipes.** Adds gentle parallax, drifting snow, ripples, film grain, or breathing glow to a photo the user already supplies. Also clean, because no copyrighted base image sits in the repo.
3. **Recipes referencing third-party artwork.** Pointing to or embedding anime stills, game screenshots, or movie frames drags DMCA risk straight back into the repository. Reject those in the curated repo.

**Who runs it.** Allpaper must not invoke an LLM or bundle an agent runtime. Doing so would destroy the zero-dependency Swift build, pull network permissions into an unsandboxed app, and force Allpaper to track shifting agent CLIs and API keys. The user's own coding agent reads and executes the recipe; Allpaper only accepts the resulting local MP4 via `allpaper set`.

## Option F, bundled agent skill to animate wallpapers

For Allpaper's target audience, a bundled agent skill beats every marketplace option because it turns the problem from "browse thousands of clips to find one that is not tacky" into "animate the wallpaper you already like, in a style that fits a quiet Mac."

### Packaging and distribution standards

The open [Agent Skills specification](https://agentskills.io/specification) defines a skill as a directory containing `SKILL.md` with YAML frontmatter: required `name` up to 64 lowercase alphanumeric and hyphen characters matching the folder name, required `description` up to 1,024 characters explaining when to activate, plus optional `license`, `compatibility`, `metadata`, and experimental `allowed-tools`. Optional subdirectories `scripts/`, `references/`, and `assets/` keep helper scripts out of the initial prompt context.

Two distribution hooks cover nearly every developer workflow with minimal code:

- **Repository convention for `npx skills`.** Placing the folder at `skills/allpaper/SKILL.md` lets users install it directly via `npx skills add gridness/allpaper` using [vercel-labs/skills](https://github.com/vercel-labs/skills), which has 44,204 stars and installs into `.agents/skills/` or global agent paths across Claude Code, Codex, Cursor, OpenCode, and other compatible clients.
- **CLI flag matching Herdr.** Adding `allpaper --skill` or `allpaper skill print` prints the bundled `SKILL.md` to stdout straight from the installed binary, with zero Node.js requirement and zero network access. It can live inside `Allpaper.app/Contents/Resources/` and get copied by `scripts/build_app.py`, just like shell completions already are.

If you later add `allpaper skill install`, keep dotfiles and multi-agent layouts safe. Different tools read `~/.agents/skills`, `~/.claude/skills`, or workspace-local `.agents/skills`, and many power users manage those directories with GNU Stow symlinks from `~/.dotfiles`. Default to printing the skill or showing the exact target path, never silently overwrite an existing file or follow and clobber a symlink target without an explicit `--force` flag, and never touch agent configs inside `brew install` post-install hooks.

### The interactive animation pipeline

A good skill should work as a short two-turn conversation rather than a blind generator:

1. **Inspect.** The agent checks `allpaper status`, checks whether the user gave an image path or wants a procedural wallpaper from scratch, and reads the image visually to inspect composition, aspect ratio, dominant colors, and natural focal points.
2. **Propose options.** The agent offers 2 to 4 concrete, subtle motion ideas tailored to a desktop background where icons and windows must stay readable. For a coastal photo, it might suggest slow tide ripple plus drifting mist, gentle cloud drift with a tiny camera sway, or quiet swaying grass in the foreground, plus an open prompt for the user's own idea.
3. **Choose backend and budget.** The agent confirms whether to use a free local script or, if the user asks for photorealistic motion and already has an API key set, a BYOK cloud video model, stating the approximate cost before spending anything.
4. **Render and verify.** The agent builds a seamlessly looping clip, encodes it for Apple Silicon hardware decode, inspects the output with `ffprobe` or `mdls` plus a quick check of the first and last frames, and writes it to a persistent directory such as `~/Pictures/Allpaper/` rather than `/tmp`. Because Allpaper reads desktop files in place, saving to `/tmp` would lose the wallpaper on reboot.
5. **Apply.** The agent runs `allpaper set <path>` and `allpaper status`, reminding the user that `allpaper clear` restores the previous system wallpaper and `allpaper lock-screen on` enables the shared lock-screen timeline on macOS 26 and 27.

### Generation backends

The skill should default to the lightest backend that fits the request and never assume uninstalled tools.

**1. Local deterministic code, default.** Zero API cost, fast iteration, works offline, and excels at procedural art, parallax, drift, ripples, snow, rain, dust motes, subtle lighting shifts, and film grain. Two toolchains exist on macOS:

- **Built-in Apple frameworks.** Swift with `CoreImage`, `Metal`, `CoreGraphics`, and `AVAssetWriter` uses zero third-party packages and matches Allpaper's stack. Compiling a helper script requires Xcode or Command Line Tools, which source builders already have, though Homebrew-only users might not.
- **Optional CLI tools.** `ffmpeg` is not preinstalled on macOS, though Homebrew installs it easily, and Python with Pillow, NumPy, or OpenCV is common. The skill can probe `command -v ffmpeg` and `xcrun --find swift` first, then choose the available path or tell the user the one-line install command.

**2. Optional local AI models.** Open-weight depth estimation or segmentation models enable clean 2.5D parallax from a single photo with modest memory. Full local image-to-video diffusion models are much heavier: they demand multi-gigabyte model downloads, substantial unified memory on Apple Silicon, and slow generation times, often yielding short 480p to 720p clips that look soft on a Retina display without upscaling. Treat these as opt-in only if the user already runs them.

**3. Optional BYOK cloud image-to-video APIs.** Useful when the user wants realistic water, fire, foliage, or fabric motion that simple shaders fake poorly. Because the user supplies their own API key in their own environment, Allpaper pays nothing and holds no secrets. Three primary APIs support seamless looping via native loop flags or first-and-last-frame anchoring in December 2026:

- **Luma AI Ray.** Per [Luma video generation docs](https://docs.lumalabs.ai/docs/video-generation), the API accepts `keyframes.frame0` and `keyframes.frame1` plus a dedicated `loop: true` parameter.
- **Google Veo 3.1 via Gemini API.** Per [Gemini API video docs](https://ai.google.dev/gemini-api/docs/video), Veo 3.1 supports first-and-last-frame interpolation, letting you pass the same static photo as both start and end frame for a loop.
- **Runway API.** Per [Runway developer docs](https://docs.dev.runwayml.com/), image-to-video endpoints accept `promptImage` with start and end frame controls on supported models, billed via prepaid credits at roughly $0.01 per credit.

Cloud video generators usually output 720p or 1080p clips lasting 4 to 10 seconds and cost roughly $0.25 to $4.80 per clip depending on model, duration, and resolution, plus extra retries. See the gaps section below regarding exact per-second rate tables. The skill should always keep cloud calls off by default, ask before calling a paid API, and warn when a 720p clip will scale onto a 4K or 5K Retina screen.

### Encoding for Allpaper's constraints

To stay near Allpaper's 0.20 W power budget across M1 through M4 Macs, the skill should encode every rendered video with these defaults:

- **Codec and pixel format.** HEVC tagged `hvc1` for QuickTime and AVFoundation compatibility, or H.264, in 8-bit 4:2:0 `yuv420p`, using `hevc_videotoolbox` or `h264_videotoolbox` when encoding with `ffmpeg`. Avoid AV1, since M1 and M2 lack hardware decode, and avoid 10-bit profiles unless explicitly asked for HDR.
- **Frame rate and motion.** Prefer 24 or 30 fps over 60 fps for calm ambient loops. Halving frame rate cuts decoder and compositor work directly with little visual loss on slow motion.
- **Audio and container.** Always strip audio with `-an`, since `LoopingVideo.swift` sets `player.isMuted = true`. Put metadata up front with `-movflags +faststart` in a plain `.mp4` or `.mov` container.
- **Seamless looping.** Prefer phase-matched procedural periods where frame `N` equals frame `0`. For short generated clips, use first-and-last-frame anchoring, a short symmetric crossfade blend over the loop seam, or ping-pong playback for gentle oscillating motion. Always verify the output has no duplicate boundary frame that creates a tiny stutter.
- **Resolution and duration.** Match the display aspect ratio and target 1080p to 4K rather than unbounded 6K or 8K frames. Keep loops concise, roughly 4 to 12 seconds, so the staged lock-screen copy inside `~/Library/Application Support/com.gridness.allpaper/NativeWallpaper/` stays small, typically 5 MB to 30 MB.

## How options E and F reinforce each other

Options F and E form a clean producer-and-library loop without touching `Allpaper.app`.

The bundled skill teaches an agent how to turn an idea or photo into an Allpaper-ready MP4. Once a user tunes an effect they like, such as "slow autumn drift over a still photo" or "two-ink risograph wave matching Allpaper's icon," the skill can save the result as a tiny folder containing `RECIPE.md`, an optional deterministic script, and a `recipe.json` metadata file with license, tags, input type, and target fps. That folder becomes a pull request into a separate `gridness/allpaper-recipes` monorepo.

Another user browses the repo's GitHub README or `index.json`, checks the recipe file, and tells their agent to run that recipe on their own display resolution or photo. The agent runs it locally and calls `allpaper set`. Users who want zero marketplace still get the interactive skill. Users who want zero agent still get a fast local wallpaper player. Allpaper itself never opens a network socket, never parses untrusted HTML, and never becomes a UGC hosting platform.

## Staged plan

1. **Stage 0, now.** Keep `Allpaper.app` strictly local and offline. Optionally add a short section in `README.md` naming a couple of clean, legal ways to get loops, such as Apple's built-in Aerials in System Settings, NASA's Image and Video Library, and Internet Archive public-domain filters.
2. **Stage 1, ship the bundled skill.** Add `skills/allpaper/SKILL.md` plus a small `references/encoding.md` file following the Agent Skills spec. Bundle `SKILL.md` into `Allpaper.app` via `scripts/build_app.py` and add `allpaper --skill` or `allpaper skill print` with shell completion updates. Test the skill against a real static photo and a procedural loop on battery against `scripts/power_benchmark.swift` to verify the encoding defaults stay under 0.20 W.
3. **Stage 2, optional recipe export and BYO recipe run.** Extend the skill with a template for `RECIPE.md` so users can save and replay their own deterministic recipes locally or from a pinned `owner/repo` commit SHA after inspecting the diff. Keep `Allpaper.app` untouched.
4. **Stage 3, curated recipe monorepo, only if users share recipes.** Open a separate `gridness/allpaper-recipes` repo containing only procedural and apply-to-your-own-image recipes, reviewed by pull request. Enforce a CI check capping folder and preview sizes, validating `license` fields, rejecting `curl | sh` patterns, and rebuilding a single `index.json`. Do not add an in-app browser or auto-execution.
5. **Stage 4, stop here unless product goals change.** Only consider a hosted binary catalog or BYO-URL downloader if Allpaper explicitly abandons its local-only, zero-dependency principle and you are ready to run moderation, DMCA registration, EU DSA notice-and-action plus an EU legal representative if outside the EU, and NCMEC CyberTipline compliance.

## Gaps and unverified items

- **EUR-Lex direct HTML fetch.** `https://eur-lex.europa.eu/legal-content/EN/TXT/HTML/?uri=CELEX:32022R2065` returned HTTP 202 behind CloudFront to direct `curl`. I did not attempt to bypass it. DSA article citations rely on indexed search summaries of Regulation (EU) 2022/2065. Verify exact article wording on EUR-Lex in a browser or with EU counsel before launching any hosted service.
- **MyLiveWallpapers.** `https://mylivewallpapers.com/robots.txt` returned HTTP 502 from `Sucuri/Cloudproxy` and `https://mylivewallpapers.com/` returned HTTP 307. Its `robots.txt` and Terms of Service could not be read directly.
- **Pexels API documentation.** `https://www.pexels.com/api/` returned an HTTP 403 Cloudflare challenge page to `curl`. Rate limits and attribution rules come from indexed Pexels snippets and should be re-checked in a browser if you ever reconsider Pexels.
- **Paddle Acceptable Use Policy sub-URL.** `https://www.paddle.com/legal/acceptable-use-policy` returned HTTP 404. Paddle's main terms at `https://www.paddle.com/legal/terms` returned HTTP 200; the multi-vendor marketplace prohibition relies on indexed Paddle AUP text rather than a direct verbatim excerpt.
- **Cloud video API exact 2026 pricing tables.** `ai.google.dev/gemini-api/docs/pricing` did not yield the Veo 3.1 pricing text via plain `curl` parsing, and Runway and Luma pricing snippets returned mixed primary and third-party sources. The dollar range in Option F is approximate. Kling AI was not checked against primary developer docs because Luma, Veo, and Runway already establish the native-looping API pattern and cost band. Check each vendor's live pricing page before putting exact dollar figures into `SKILL.md`.
- **DesktopHut DMCA page body.** `https://www.desktophut.com/page/dmca` returned HTTP 200, yet the extracted top slice was navigation markup. Its anti-scraping and licensing rules were verified directly from `https://www.desktophut.com/page/terms-of-service` and `robots.txt`.
- **Power benchmark on skill-generated clips.** No generated video was benchmarked with `scripts/power_benchmark.swift` during this research. The HEVC/H.264 8-bit 4:2:0 24 to 30 fps defaults are grounded in Apple's hardware-decode docs and need a real paired measurement during Stage 1.
