# Media and typography

The local media manifest targets the company Sese project `yypzjpoclkaoxpnawuoj`. After importing the source catalog and copying the editorial objects, apply the [catalog URL update](../Backend/operations/company-catalog-urls.sql) in the company database. Verify object paths, SHA-256 digests and MP4 range responses against the manifest. The dated checks below record the deployment they examined.

## Hosted Shorts

The default Shorts feed uses 9:16 H.264 MP4s and matching JPEG covers from the public `editorial/shorts/v1/` prefix. Each clip is 720 × 1280, 30 fps and silent. The [Shorts media manifest](ShortsMedia.json) records authors, exact source URLs, licenses, excerpt timing, and SHA-256 digests.

| Short | Source and license |
| --- | --- |
| How a fox costume moves | [Wide take](https://www.pexels.com/video/enchanting-female-in-vibrant-fox-themed-costume-32542808/) and [close-up](https://www.pexels.com/video/artistic-cosplay-portrait-with-fox-ears-32542810/), TBD Tuyên. The two-shot edit adds original costume commentary. [Pexels License](https://www.pexels.com/license/) |
| Follow the conga line | [NärCon Sommar 2025](https://commons.wikimedia.org/wiki/File:N%C3%A4rCon_Sommar_2025_-_conga_line_of_furries.webm), Rose Abrams. The portrait edit and cover use [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). |
| A costume meet-up hug | [Diti hugs Natalie](https://commons.wikimedia.org/wiki/File:Diti_hugs_Natalie.ogv), [Dimitri Torterat](https://diti.me/). Trimmed, reframed and muted. [CC BY 2.0 France](https://creativecommons.org/licenses/by/2.0/fr/) |
| Ask before you snap | [Fursuit Etiquette](https://commons.wikimedia.org/wiki/File:TITANIA_-_Fursuit_Etiquette_%282024%29.webm), TITANIA. Source edit by Jayvee Enaguas. Reframed, muted and captioned. [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) |

## Additional hosted Shorts

These four silent portrait edits each use a separate original recording and an existing community publisher. The Shorts media manifest records each source, edit and output hash.

- **A pose in the plaza**. AccessAccess · CC BY 3.0. [Original footage](https://commons.wikimedia.org/wiki/File:Anime_Los_Angeles_2023_-_Danganronpa_Cosplay_Gathering_%28Friday%29.webm). [License](https://creativecommons.org/licenses/by/3.0).
- **Inside a Comiket photo call**. Benlisquare · CC BY-SA 4.0. [Original footage](https://commons.wikimedia.org/wiki/File:Cosplay_photography_at_Comiket_105.webm). [License](https://creativecommons.org/licenses/by-sa/4.0).
- **A walk through Gamescom**. REZATA · CC BY 3.0. [Original footage](https://commons.wikimedia.org/wiki/File:Gamescom_2023_-_Cosplay_Music_Video_-_Short_Cut_Version_-_4K.webm). [License](https://creativecommons.org/licenses/by/3.0).
- **Pyrkon parade colors**. Rose Abrams · CC BY 4.0. [Original footage](https://commons.wikimedia.org/wiki/File:Pyrkon_2026_furry_parade.webm). [License](https://creativecommons.org/licenses/by/4.0).

## Earlier publisher sources

These records preserve their catalog IDs and original sources for existing interactions and relevant catalog details. Disney film and trailer distribution permissions are not on record.

| Title | Source | Delivery |
| --- | --- | --- |
| Fur of a Skunk | [Walt Disney Animation Studios](https://video.disney.com/watch/fur-of-a-skunk-clip-zootopia-52a6c8bd00ca6db8f3d66e46) | Publisher player |
| Elephant in the Room | [Walt Disney Animation Studios](https://video.disney.com/watch/elephant-in-the-room-clip-zootopia-52a58cd278a2716e6d326035) | Publisher player |
| Judy Hopps Costume Evolution | [Disney Style](https://video.disney.com/watch/judy-hopps-costume-evolution-disney-style-55aa81bc4baee7cf2bb99b82) | Publisher player |
| Judy and Nick at Disneyland | [ANDA](https://www.youtube.com/watch?v=4TLk5ZyGN9w) | YouTube source |
| Japan Expo Cosplay | [The Eighty Sixth Floor](https://theeightysixthfloor.com/japan-expo-cosplay-2022/) | Publisher source |
| Flash at the DMV | [Walt Disney Animation Studios](https://www.youtube.com/watch?v=bY73vFGhSVk) | YouTube source |
| Gary at the Gala | [Disney Japan](https://www.disney.co.jp/movie/zootopia2/news/20251204_01) | Official Japanese-dubbed film clip on the publisher's player |
| Zootopia 2 Official Trailer | [Disney Video](https://video.disney.com/watch/zootopia-2-trailer-63b2807aa1399deb74651fcd) | Publisher source |

## Photos

- **Anime Expo 2016**, Oliver Ayala / Dapper Geek News. [Source and attribution](https://commons.wikimedia.org/wiki/File:Cosplay_of_Judy_Hopps_and_Nick_Wilde_from_Zootopia_at_Anime_Expo_2016_(28086759383).jpg). [CC BY 2.0](https://creativecommons.org/licenses/by/2.0/). Original unmodified JPEG, 864 × 1080, 441,664 bytes, SHA-256 `fb9f94346c8a4cd114469ae5b66f7e067dddd999ae7baedecc409ad20827f6e0`. The image was visually checked for the real Judy and Nick costumes and retained the photographer's credit. It is in the gallery and supplies three optional avatars: Judy Hopps, Nick Wilde, and the duo. The circular avatar choices crop the display only. The profile editor links to the photo credit and license.
- **KodachiCon 2026**, Rose Abrams. The gallery loads the 1536 × 2048 JPEG from Supabase Storage at `editorial/sese-media-v1/fan-duo.jpg`. EXIF metadata was removed, and the image data was preserved. SHA-256 `48b8b85ac9d672f4154b4fd2c57fc31b26aee82752186e292d9baa49407abcc7`. [Source and attribution](https://commons.wikimedia.org/wiki/File:KodachiCon_2026_19_-_Judy_%26_Nick.jpg). [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

Photographed people appear as editorial subjects. They are not presented as accounts, endorsers or message recipients.

Member avatars use the selected portrait or a stable choice from the credited cosplay photos. Each hosted Short links to its community publisher using the account ID and profile portrait. The video credit identifies the source author and license independently of the publisher.

The eight editorial desks use eight individually sourced costume portraits. Each delivered JPEG is a 320-pixel square crop. Each photograph is independent of the Shorts, their covers and the member avatar gallery. The [editorial portrait manifest](../App/CommunityContent/EditorialPortraits.json) records the photographers, original files, licenses, crop rectangles and hashes. Each crop retains its source license. The Media credits page links to each original file. Older app builds keep their existing portraits.

## Additional cosplay sources

The following sources are retained for selection. Preview-frame or photo-byte retrieval is still pending, so these entries have no in-app media card.

| Material | Original source | Credit or license |
| --- | --- | --- |
| Judy and Nick cosplay duo | [YouTube Short](https://www.youtube.com/watch?v=-ZsQw3SzmTk) | The 86th Floor: Cosplay and Cons |
| Judy and Nick costume showcase | [YouTube Short](https://www.youtube.com/watch?v=Dx5UJNyd82w) | The 86th Floor: Cosplay and Cons |
| Judy and Nick in Times Square | [TikTok original post](https://www.tiktok.com/@bennydrama7/video/7566285565943893278) | Benito Skinner and Mary Beth Barone |
| Judy and Nick at WonderCon 2018 | [Wikimedia Commons photo](https://commons.wikimedia.org/wiki/File:Nick_and_Judy_WonderCon_2018.jpg) | RightCowLeftCoast, CC BY-SA 4.0 |
| Judy and Nick at Animation-Comic-Game Hong Kong 2022 | [Wikimedia Commons photo](https://commons.wikimedia.org/wiki/File:Cosplayers_of_Judy_and_Nick_at_ACGHK_2022_-_D2T1655.jpg) | Jason Kwok, CC BY-SA 4.0 |

## Generated artwork and type

ImageGen generated every navigation icon, toolbar icon, portrait background, and district image separately. The launcher was replaced with owner-supplied artwork on November 13, 2026. The [artwork manifest](Artwork.json) records the source, Storage object paths, and hashes. The interface uses Fredoka and Comic Neue, with their SIL Open Font License files in the font resource folder. UIKit-provided system surfaces follow the operating system's accessibility and typography behavior.

## City exploration and wallet artwork

The interactive city map uses an ImageGen 4:3 aerial illustration of City Center, Sahara Square, Tundratown, and Rainforest District. UIKit overlays the district controls on the corresponding areas. The wallet and its activity use a separate ImageGen diamond with a transparent canvas. The artwork manifest records both source files and the verified public Supabase object hashes.

## Storage and build delivery

- The two gallery photos and 21 generated images are stored in Sese's `editorial` bucket. The gallery, member avatar choices, and interface artwork load over HTTPS with an in-memory image cache. Chat attachments use the private `chat-photos` bucket.
- The Xcode target decodes `Configuration/AppIcon.base64` and verifies the launcher SHA-256 in `Docs/Artwork.json` before asset catalog compilation. The owner-supplied launcher is preserved as a tracked text build input; the reconstructed PNGs in `AppIcon.appiconset` and `EntryLogo.imageset` remain ignored. The welcome and account screens share this bundled image. Icon preparation works offline and never downloads the superseded launcher.
- For Shorts replacements, download a licensed source into a temporary directory. Inspect representative frames and export a 9:16 fast-start MP4 and a matching JPEG. Upload both to a versioned Storage path and verify public HTTPS, SHA-256, and MP4 byte-range support before switching catalog references. Record the source, license and edits in the manifest, then remove the temporary copies. Keep image and video payloads out of Git.

## Shared icon artwork

`App/CommunityContent/IconArtwork.plist` contains text-encoded copies of the original 19 individual ImageGen assets used for navigation, toolbars, reactions, wallet diamonds, and consent. It also contains the horizontal More icon and illustrated skyline used by app-owned dialogs, available offline. The More artwork uses three mint enamel dots with gold rims; the skyline shows moonlit violet rooftops with amber windows. Both generated originals and bundled derivatives are identified by SHA-256 in the artwork manifest. The existing filled originals were verified against `Docs/Artwork.json`. The outline artwork retains the original ImageGen source and planned Storage paths in the same manifest. Using these copies for controls keeps all icon variants available on first render, including before the two outline originals are published. The application still uses the existing 48-point icon targets.


The reaction loader measures these bundled variants by their visible silhouette rather than the original padded canvas. The avatar and all icon variants share a 40-by-40-point visible presentation, including both Like and Save states. This supersedes the earlier narrower bookmark and shorter heart presentation. Source-specific content bounds exclude transparent margins and peripheral glow. UIKit prepares these display copies once in memory from the original, individually generated art; no source artwork is replaced. If the bundled images change, update and visually verify all icon content bounds together.


Verified on November 12, 2026 on Sese UI Acceptance (iPhone 17 Pro) using the current workspace build. Serial UI testing toggled and restored both reactions, confirmed acknowledged count updates and creator totals, and captured the original and toggled states. Visual comparison confirmed matching heart and bookmark footprints across states. Evidence: `/private/tmp/SeseReactionSize.xcresult` and `/private/tmp/sese-reaction-size-screens/`. The test passed with zero failures and preserved the initial reaction states.


Comments and Share use the existing hosted ImageGen PNG bytes, verified against `Docs/Artwork.json`, as bundled text-encoded data. Their original canvases are 156 by 156 and 156 by 104 pixels, with visible content bounds of 108 by 114 and 81 by 82 pixels respectively. Display normalization removes this unequal padding before mapping each shape into the same 40-point square as the avatar. No new artwork, remote write, native symbol, or button background is introduced.


The global icon standard is `Theme.iconSize` (40 points), reduced from 48 at the owner’s request. `Theme.iconTouchSize` remains 48 points for icon-only controls. All 19 app-owned icon variants are loaded from the bundled text-encoded `IconArtwork.plist` and normalized centrally by `Artwork.iconImage`. Toolbar controls, labeled actions, tab items, wallet diamonds, and both consent states use these same prepared images without independent 25/27/34/36/40/52/58-point scales. Labeled actions stack their icon above the title to preserve the fixed artwork size on narrow screens. Original PNG hashes remain in `Docs/Artwork.json`; originals have not been replaced. Backgrounds, maps, editorial images, and large profile portraits remain content imagery.


The Video options control reuses the individually generated settings artwork at the shared size instead of a small typographic ellipsis. The filled heart's low-opacity peripheral backdrop is cleared in its in-memory display copy, keeping its opaque illustration and the original source file intact. This prevents a rectangular haze from appearing over the video after content-bound normalization.


The latest owner preference is a smaller global footprint: 40 points for visible icon artwork, with 48-point touch targets. Shorts artwork and compact avatars are centered within those targets. Native tab labels use a two-point position adjustment, avoiding the clipping caused by the earlier 48-point icons and larger text offset. All icon states still share the same prepared size.

### Final 40-point acceptance

On November 12, 2026, the current workspace build and the UI test runner build succeeded. Two serial UI tests passed with zero failures on Sese UI Acceptance (iPhone 17 Pro): `testGlobalIconScreens` and `testIconsCountsCreatorTotalsAndTabReturn`. The test runner used the app built from the main workspace. Screenshots covered entry, all five tabs, wallet, settings, and both reaction states. Visual review confirmed the 40-point artwork, readable tab labels, consistent wallet diamonds, and matching saved/unsaved footprints. Both reactions were restored after the count and creator-total checks. No purchase was initiated by these tests. Evidence: `/private/tmp/SeseIcons40Acceptance.xcresult`, `/private/tmp/sese-icons-40-screens/`, and `/private/tmp/sese-icons-40-acceptance.log`. This is focused icon and navigation acceptance, not a new full application or production-payment certification.

## Owner-supplied launcher replacement

On November 13, 2026, the owner provided `/Users/apple/Downloads/241/logo.png` and requested it as the Sese app logo. The 1024-by-1024 image is used uncropped and unscaled. Its alpha channel was fully opaque; the build input removes that redundant channel without changing any RGB pixels. `Docs/Artwork.json` records the source and prepared hashes and preserves the former launcher record under `supersedes`. The supplied Downloads file is unchanged.

Verification: decoded the tracked source through the actual preparation script into a fresh temporary output, verified its digest, dimensions, RGB pixel equality and lack of alpha, then verified the repeat preparation path. The AppIcon descriptor and both project configurations refer to the prepared asset. This replacement did not include an app build, simulator installation, or App Store publication.

## Shorts playback control

Pausing a Short reveals a centered, right-pointing mint enamel triangle. The transparent ImageGen artwork is bundled in `IconArtwork.plist` and uses the shared 40-point icon size and 48-point touch target. The button has the VoiceOver label “Play video”. Resuming playback hides the icon.

## Discussion profile Shorts

Hem & Thread publishes *Emerald at Gamescom*, Frame Finder publishes *Blue ribbons at SMASH*, and Cue Card publishes *A star at Wonder Festival*. Each uses a different licensed recording. The source creators, licenses, edit notes and hosted file digests are recorded in [the Shorts manifest](ShortsMedia.json). Each profile receives the sum of its video counts, including labeled editorial estimates and subsequent member reactions.
