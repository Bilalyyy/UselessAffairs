# Parliamentary proceedings

The public gallery stages one non-binding debate per eligible ordinary sitting. Ten fictional members can serve in any office. A draw without replacement assigns the Motion, Opposition and Speaker. The clerk saves all three identities and a single dossier with the first reservation.

| Turn | Office | Prior speeches supplied |
| --- | --- | --- |
| Opening motion | Motion | None |
| Opening objection | Opposition | Opening motion |
| Reply | Motion | Both openings |
| Rebuttal | Opposition | First three speeches |
| Procedural adjournment | Speaker | All four speeches |

Each intervention uses a fresh conversation and one free tool call. The Motion defends the dossier's thesis and the Opposition defends its antithesis. Each receives the same assignment again on their second turn. The Opposition receives the actual speeches in place of the original ballot question. The Speaker has no assigned side and draws a reason to adjourn from the exchange. Members have no research tools and cannot write to the official case.

The writing target is about 240 characters per speech. A margin of 240 additional characters brings the hard limit to 480 Unicode scalars in both the tool schema and the local validator. Shorter contributions are welcome.

The shared playback clock starts when the full transcript is filed, or at the five-minute examination if filed earlier. Each speech gets roughly three words per second plus a one-second pause, with a minimum of six seconds before scaling. The clerk shortens the intervals proportionally when the exchange would exceed 90 seconds or run past the scheduled publication. Visitors arriving after adjournment can read the full record immediately.

## Dossier

The clerk reads the winning question, aggregate result and selection reason from the closed ballot. A fictional exhibit has its own field. The clerk includes up to four valid, distinct search receipts, favouring recent evidence. If the inquiry has no receipts, the winner's verified screening material can supply them. A published ruling may be included when its title shares at least two significant terms with the question. The comparison considers the latest 24 publications.

Fluent handles storage and transactions. Bound SQLite JSON projections select the two arguments and search receipts from the matching investigation. Selecting the progress field through Fluent would also decode the private draw and the ruling. The original thesis and antithesis retain their roles even when the Minister sees them in reverse order. URLs are validated and deduplicated locally. The model receives excerpts only.

## Isolation and recovery

The quarter-hour schedule registers the parliamentary reader and the separate worker command. Neither startup nor a web request initiates generation. The official case can finish even if the House never sits.

The clerk checks the active consultation and the actual assignment on each reservation. Ordinary investigations can fill a vacant appeal, clarification or ex officio slot. A hearing called in that sitting excludes a debate even when its original booking was earlier. Suspended cases and past sittings cannot start new speeches. A completed broadcast remains available after publication.

The worker exits without drawing members or reserving credits until both valid positions exist. A later invocation can then start the debate. The worker protects a full quarter's allocation for official work. Each call shares the time left among the outstanding speeches, with a 45-second ceiling and a minute reserved for the broadcast. If fewer than 15 seconds per speech remain, no further call is reserved.

Each reservation and its parliamentary Treasury entry commit together against the consultation. Each attempt uses one shared deliberation slot. The provider call runs outside the transaction. Only the next unreserved turn can start. A restart between validated speeches resumes with the same cast and dossier. An uncertain or invalid call consumes its reservation and stops that debate permanently. No partial transcript is published. The five-call ceiling has no retries or paid fallback.

## Public gallery

1. Run the database migrations and set `PUBLIC_CONSULTATION_SCHEDULE=sessions` for the HTTP service and the worker. Daily schedules retain their existing routes. The additive table can remain in place across schedule changes.
2. Schedule `Scripts/daily-cycle "$MUA_MODEL"` once every five minutes. With a session schedule and OpenRouter discovery, the launcher runs `parliament --openrouter "$MUA_MODEL"` after the official cycle, even if Buffer is disabled. It sends a termination signal after 240 seconds and allows five more seconds before a forced stop. A parliamentary failure leaves the core exit status intact and allows communications to proceed. The next wake checks the saved dossier again.
3. For an eligible ordinary case, the consultation card counts down to admission four minutes and 45 seconds into the sitting. Admission is 15 seconds before examination, even if the worker wakes late. At the deadline the card checks access with the server. The record, minutes and 3D routes all enforce the opening time. With the player installed, **Enter the public gallery** and **Live · Attend the sitting** lead directly to `/parliament/<sitting-id>/gallery`. The animated admission screen checks the minutes every 15 seconds while the House convenes, then follows the public speech clock. Its notices reflect the number of released speeches. The card and waiting room apply the clerk's time and budget checks to the remaining speeches. Missing briefs can still arrive. If the Clerk cancels the sitting, visitors already waiting and those following an outdated invitation see the closure notice. Polling stops on closure or withdrawal. A reserved intervention has up to 45 seconds for the reply and a five-second grace period for filing. Neither view reserves a call.
4. Once the Speaker’s intervention is public, the gallery automatically reloads the same URL once to receive the complete cast, speeches and recording-specific security policy. The existing audio wait and caption fallback then apply. The written record at `/parliament/<sitting-id>` remains optional and offers **Watch the debate in 3D** after the same release check. A visitor can watch the entire performance from the beginning, independently of other visitors. The written record stays available without JavaScript or WebGL.
5. The consultation card uses its regular one-minute checks to display **Live · Attend the sitting** during the broadcast and **Watch the replay** after adjournment. A short exchange can finish between checks. Without the player, the card links to the written record and labels it accordingly. The homepage links to the recording for the latest published decree when available. A new decree without a recording removes the previous link, even if the two cases share a title.
6. The consultation and decree registers offer **Watch the debate** for each available replay. The decree page links to the recording and the transcript above the written arguments. The transcript remains accessible without the player. Each register checks the displayed sitting IDs in one query, including on search results and older pages. The player and models load only when the visitor enters the gallery.

The gallery and the registers use the same Fluent query for completed broadcasts. Fluent cannot compare the number of speeches in a JSON array with the reservation count or check a nested sitting ID directly. A SQLite predicate checks both without returning private dossiers to the registers. The archive regression test places a truncated transcript and a mismatched dossier alongside a playable debate and verifies that only the valid recording is linked.

The written record and 3D gallery disclose that AI generated the debate. The record shows the posted cost at adjournment. The gallery shows it when playback ends and hides it again on rewind or replay. Playback incurs no charge.

The screening page receives the sitting number, public question, saved appointments and five released speeches. Optional fields supply the posted cost, the public MP3 URL and the five speech lengths. Leaf escapes the data, which the adapter reads as text. The browser downloads the robot, cymbalist and three appointed models only on the screening page. **Begin proceedings** starts the opening with sound.

**Exit gallery** stays in the upper right from admission through adjournment. The link works without JavaScript or WebGL. Escape activates the same link during admission and playback. The exit, adjournment link and transcript all lead to the ruling for that sitting. If the decree was pending when the page loaded, `/parliament/<sitting-id>/decision` checks for publication at click time. If the ruling is still pending, the visitor sees the case status in the corresponding consultation.

If audio stalls for two seconds during playback, the opening continues silently from the last frame. Losing the graphics context pauses the sitting and restores the link to the written record. Playback can resume when the browser restores the context.

Run the asset build below before starting Vapor locally or building a Docker image. It generates `Public/assets/parliament/3d/` alongside the separate offline study. The release workflow packages only the public assets. Vapor checks the player script, stylesheet and all twelve 3D models at startup. If any required file is missing, unreadable or empty, the written minutes remain available and Vapor omits the replay route and links.

## Recording and playback

Voice synthesis is optional. Apply `CreateParliamentaryRecordings` and `CreateRecordingAttempts` with the normal migrations. With the service listening on loopback port 8080, run `Scripts/voices/install` once from the deployed project. Use CPython 3.13 or 3.14 with venv and pip, curl and Linux ionice. The installer creates a private environment under `runtime/kokoro`, installs pinned wheels and verifies the two [Kokoro v1.0 model files](https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.0) by SHA-256. The assets remain outside the deployment bundle. Removing the `runtime/kokoro/ready` marker suspends automatic narration.

Configure a dedicated [Tigris bucket](https://fly.io/object-storage/) for public MP3s. Allow anonymous object reads and CORS GET from the site's exact public origin. Keep listing and writes private. Assign the [Fly connector](https://docs.fly.io/sprites/sprites-2/connectors) to this Sprite only, with write access scoped to the bucket's `parliament/*` prefix. Set `MUA_TIGRIS_BUCKET` or put just the bucket name in `runtime/kokoro/bucket`. Use one DNS label. Never put credentials in either setting.

The adapter expects `sprite-env connectors find tigris` to return a connected Tigris gateway and uses path-style PUT at `<gateway_base_url>/<bucket>/parliament/<sitting>/<sha256>.mp3`. Verify this contract with a test bucket and the connector's usage snippet before enabling the schedule. Confirm that a browser can fetch the resulting object directly from `https://<bucket>.t3.tigrisfiles.io` as `audio/mpeg` without credentials or redirects. The gallery permits only the specific delivery origin for that replay.

In session mode the five-minute launcher starts `record-parliament` after the written debate worker, alongside communications. It accepts work during the first 90 seconds of each five-minute interval. The launcher stops the command after 195 seconds and allows five seconds for shutdown. The current sitting takes precedence over the previous one. One claim per sitting may be retried once after four minutes. The helper locks the engine across processes. After suspension the worker checks that its four-minute claim is still valid before uploading and again before posting the charge. A replacement claim invalidates the previous token.

The worker reserves at most one recording per five-minute wake. When neither priority sitting needs work, it selects an older complete debate without a receipt. Unattempted sittings go first, followed by the least recently attempted. Each archive has two additional attempts, including sittings that exhausted their original allowance before the migration. Repairs reuse the saved cast and speeches. They require no new model or search calls and use the same watchdog, upload and Treasury transaction as routine recordings. A missing object with an existing receipt requires separate investigation.

The private `parliamentary_recording_attempts` journal records the wake, sitting, reservation time, routine or repair attempt number and outcome. An unfinished reservation becomes `interrupted` on the first wake after its lease expires. Other failures identify the stage and a bounded cause such as `synthesis.swapPressure`, `synthesis.siteUnresponsive` or `upload.http_403`. The journal omits speech text, credentials and raw errors. Retain it alongside the receipts to preserve the retry limit. Rolling back this migration removes that history.

While an archive awaits repair, the gallery offers immediate captioned playback and the minutes show the same temporary notice. Opening either page cannot start a repair. Once a recording is delivered, the next visit uses its MP3 and updated cost. If both repairs fail, captioned playback remains available without a promise of later delivery.

Synthesis can overlap the staged release of a complete transcript. The single public PUT waits for the last speech and has a 15-second timeout. A late wake or a storage outage can leave the captioned replay available before the audio. When narration is configured, the visible gallery checks `GET /parliament/<sitting-id>/recording` every 15 seconds until delivery or expiry. The endpoint is read-only and requires release of the final speech. The HTTP service reads the configured bucket and the local readiness marker at startup. Only the validated public origin enters the gallery's connection policy.

Admission waits for the decoded recording. While it is pending, the gallery displays rotating notices and an animated waveform. Reduced motion keeps the waveform still. The written record remains accessible. If narration is unavailable, fails or takes over 90 seconds including stage preparation, the visitor can start with captions. A late delivery upgrades the start button. If the voices arrive during a performance, **Replay** uses the measured timings without interrupting the current viewing. The minutes and closing statement update the posted cost when the recording arrives. No new synthesis is requested by a viewer. The gallery reads the receipt and attempt journal in one snapshot. If the last routine wake is already taken, only a recording still in progress for this sitting keeps the gallery waiting. The browser also enforces a 31-minute deadline.

Each member keeps a distinct voice across sittings and roles. Harold Finch uses Michael and Florence Beckett uses Sarah, both with American pronunciation. The other eight members retain their British voices. The renderer checks that all selected voices are available before synthesising the first speech.

Inference runs on passages of up to 110 characters to limit peak memory. The renderer prefers sentence and clause boundaries and keeps a longer single word intact. It joins the passages before normalising each intervention. The MP3 and the five timing entries still follow the original speaking order. On Linux the inference process sets the glibc memory mapping threshold to 128 KiB so large temporary buffers can be released between passages.

The child receives only the lines, voice IDs and speeds. The production supervisor allows 165 seconds, one low-priority CPU thread and 2,500 MiB of virtual address space. It checks memory before launch and samples it every second. Synthesis stops above 1,500 MiB of resident memory or below 160 MiB of available memory.

Swap counters cover the entire VM. The supervisor tolerates isolated reclamation bursts but stops at 48 MiB written in one sample, 8 MiB or more in each of two consecutive samples, or 96 MiB across the recording. It checks the homepage over loopback before launch, every two seconds and immediately on swap activity or below 256 MiB available. A failed response or a round trip exceeding 400 ms stops synthesis. The launcher adds an outer timeout. Voice generation cannot change the ballot, the official clock or the text. Preparing a replay never initiates synthesis.

A valid receipt and its civic charge commit together. Treasury records one M$ per started processor second for a delivered performance. Failed attempts have no delivery fee. Keep the journal and the recording table together when restoring a backup. An older binary that cannot decode the narration service requires a pre-upgrade database backup. SQLite stores the public URL and measured timing. The worker discards local inputs and audio after rendering. The launcher sweeps abandoned temporary files after one hour. Manage retention at the bucket. An expired object leaves the transcript and original charge intact.

The browser loads the MP3 alongside the models and checks it against the SHA-256 digest in the object key before decoding. If decoding has not finished by the end of the opening, that performance keeps the caption clock throughout. Each voiced replay uses a single mono MP3 with five measured 24 kHz frame counts including pauses. The Web Audio clock drives speech changes, camera reactions and timed captions. Jaw motion follows local signal energy. Subtitle pages are estimates within each intervention. Seeking or resuming starts a new source at the matching offset. Mute carries over from the opening. If a recording is unavailable, the visitor can still watch the captioned performance. A blocked or interrupted audio context releases the clock to the silent player.

### Music in the public gallery

At admission and on each **Replay**, the browser draws one of three original scores with equal probability. It loads only the chosen loop and finale from `Public/assets/parliament/music/`. Consecutive draws of the same score reuse the decoded pair. The choice stays local to that viewing and creates no ledger entry. The three scores were generated with OpenAI Sound and edited offline.

| File prefix | Score |
| --- | --- |
| Royal | The Royal Commission |
| Formalities | The Department of Excessive Formalities |
| Importance | An Affair of National Importance |

The address keeps its own soundtrack. The loop begins with the chamber shot, drops in level for recorded speeches and fades before adjournment. The matching finale plays once over the closing statement. Mute controls both music and speech. Pause, seeking and tab suspension retain the selection. If either music file fails, the debate continues with the available narration and captions.

### Indignation

A reaction shot shows a listener performing the existing `Indignation` clip. Each member has a distinct sound in `audio/indignation.ts`. The public player loads the three appointed members' effects when the visitor enters. These short recordings were generated with OpenAI Sound, trimmed and mixed locally.

Markers use seconds in each member's own animation. The camera gives every reaction the same 2.6 seconds, while the portrait viewer plays the original clip at its own speed. Both players trigger an effect only when the gesture moves forward across a marker. Eleanor Pritchard taps her pencil twice. Seeking, listening, speaking and automatic playback with reduced motion produce no gesture sounds. The shared mute button also silences effects.

To check a cue, open `members.html` after building the gallery, select a portrait and press **Indignation**. The explicit preview remains available with reduced motion enabled. When changing a gesture, check the sound against the visible movement at both speeds.

## Verification

Run `sh Tests/Scripts/daily-cycle.sh` to check both the recording supervisor and the launcher. The supervisor tests use only the Python 3 standard library. Run `swift test --filter 'Parliament|RecordingRepairTests'` from the package directory. The tests use an in-memory database, simulated model replies and a mock Tigris transport. Run `npm test` under `Resources/Assets/Parliament` for audio timing, seeking and fallback tests. Run `node --test Tests/Frontend/parliament.test.mjs Tests/Frontend/progress.test.mjs` to check admission, live updates, reconnection and adjournment.

## Chamber study

The independent Three.js set lives in `Resources/Assets/Parliament`. It has no route, database connection or agent dependency. With Node 20 or newer, run the following from the repository root.

```sh
cd Resources/Assets/Parliament
npm ci
npm test
npm run build
```

Open `runtime/parliament-3d/index.html` from the repository root in a WebGL 2 browser. Keep the generated directory together when sharing the offline preview. It includes the Three.js licence. The preview works offline when opened directly from disk.

Choose a camera with the five buttons or keys 1–5. Drag or use the arrow keys to look around. Zoom with the wheel or plus and minus keys. Double-click to restore the current view. H toggles the controls, Escape restores them and Home returns to the public gallery. The default rehearsal uses the following cast.

| Key | View | Member | Standalone model |
| --- | --- | --- | --- |
| 2 | `index.html#motion` | Beatrice Ashford | `beatrice-ashford.glb` |
| 3 | `index.html#speaker` | Sir Reginald Whitmore | `sir-reginald-whitmore.glb` |
| 4 | `index.html#opposition` | Eleanor Pritchard | `eleanor-pritchard.glb` |
| 5 | `index.html#minister` | The Minister | `minister.glb` |

Only the active close-up plays a listening loop. **Test speech** triggers a silent articulation study. **Indignation** plays the member's objection once. Both gestures move the head, so only one can run at a time. Reduced motion switches to straight cuts and disables automatic motion. Both buttons remain available.

The build writes ten seated members, the standing Minister and the cymbalist to `runtime/parliament-3d/`. The gallery embeds the two mechanical performers and loads only the three appointed members in parallel. Each seated member includes the resolved clips and its own skeleton instance. The protractor and pencil follow hand joints. The plate, desk shadows and extra fabric detail belong to the preview.

### Casting a sitting

Choose **Draw lots** in the local preview to rehearse with three different members drawn without replacement. The link stores their assignments. Reloading or replaying keeps the same cast. To stage a specific combination, use the model names without the file extension.

```text
index.html?motion=sir-reginald-whitmore&opposition=edmund-blackwell&speaker=eleanor-pritchard#debate
```

The example entry point owns the draw, the local transcript and the plate. A host with an existing draw calls `openGallery` from `preview/gallery.ts` once with the complete sitting and the gallery markup in place. Pass the exact registered names. No query parameters, random draw, provider call or server connection are needed by the renderer.

```ts
await openGallery({
  number, question, lines, // Five speeches in floor order
  cast: { motion: 'Victoria Langley', opposition: 'Florence Beckett', speaker: 'Arthur Pennington' },
});
```

Missing, unknown or repeated names stop the sitting before any model request. Only registered model identifiers reach the loader. A missing or mismatched portrait cancels the remaining downloads and stops the rehearsal. Each member brings their own gestures and hand-held objects. Desk height follows the resting hands while the gavel stays with the chair. The room receives three measurements and has no knowledge of the members. Tests cover all 720 assignments and project the ten portraits at all three stations on landscape and narrow screens.

### Roll of Members

Choose **Roll of Members** or open `members.html` to inspect the ten portraits. Each member has a direct link such as `members.html#beatrice-ashford`. The portrait viewer loads only the selected member. Over HTTP it requests the standalone GLB. When opened from disk it reads the matching script in `portraits/` to avoid local file restrictions. Keep that folder with the offline viewer. Select a name or use the arrows, then try **Close-up**, **Test speech** and **Indignation**. The viewer uses the high desk for Whitmore and a bench for the other portraits. This choice does not assign an office in a sitting.

| Member | Exhibit | Personal gesture | Standalone model |
| --- | --- | --- | --- |
| Arthur Pennington | Graduated ruler | Counts three units and displays the scale | `arthur-pennington.glb` |
| Edmund Blackwell | Magnifying glass | Examines the evidence from either side | `edmund-blackwell.glb` |
| Beatrice Ashford | Itemised receipt | Checks the amount and raises the bill | `beatrice-ashford.glb` |
| Winston Fairchild | Tablespoon | Emphasises his point with a nod | `winston-fairchild.glb` |
| Victoria Langley | Official stamp | Brings the seal down on the desk | `victoria-langley.glb` |
| Harold Finch | Brass key | Scans the benches for another claimant | `harold-finch.glb` |
| Florence Beckett | Shears | Cuts the discussion short | `florence-beckett.glb` |

The seven portraits in `characters/members/` compose facial proportions, hair, clothing and a hand-held exhibit independently of the motion profiles. The right grip is the exhibit's local origin. The roster test compares the exported names with the Swift draw. Each model also runs the shared rig, glTF round-trip and desk-clearance tests.

### Minister and mechanical cabinet

Select **The Minister** or press **5**. **Open hatch** and **Close hatch** operate the two doors. Press the button during travel to reverse them. **Close-up** switches between the portrait and the cabinet. Changing seats or enabling reduced motion completes any pending door movement immediately.

The Minister is a separate rigid assembly in `characters/minister/`. The exported `Minister` node scales the centimetre drawings to metres. The independent head pivots at the top of the neck. The two halves of the seal are attached to `HatchLeft` and `HatchRight`. The reversible `OpenHatch` clip turns the leaves outwards through 116 degrees in 1.2 seconds. Cabinet lighting and portrait focus are gallery effects.

### Cymbalist

Choose **Close-up**, then **Open hatch**. Once the doors are fully open the cymbalist plays a silent double stroke. **Clash** replays it on demand. With reduced motion enabled, only the button starts a performance. Reversing a partial closure keeps the same performance. Closing the doors completely enables the next automatic performance. Leaving the Minister's view stops playback. No continuous animation runs behind closed doors.

The gallery attaches the independent `cymbalist.glb` to `CymbalistMount`, a sibling of the doors. The origin is on the compartment floor, with local +Y up and +Z towards the lectern. The reserved volume in mount coordinates is 24 cm wide, 29 cm high and 20 cm deep, centred horizontally and in depth. The exported mount records these dimensions in `extras.clearanceCentimetres`. Both standalone assets use metres. The gallery compensates for the parent scale when attaching the performer. The seat, gauges and overhead lamp stay with the cabinet.

The rig in `characters/cymbalist/rig.ts` derives each elbow from the shoulder and grip positions. The hands and instruments move together. The `CymbalClash` clip in `animation/cymbalist.ts` samples the arm poses, head movement and blinks over 2.36 seconds. The two arms share geometry and have separate animation tracks. Tests sample the exported clip to check clearances, wrist and elbow alignment, two contacts without overlap and the return to rest.

The Minister tests reload the binary asset, check the opening with rays and test the reserved space against the mesh triangles at rest and at twelve points along the swing. They also exercise reversal and verify the portrait and cabinet framing at desktop and phone aspect ratios.

### Opening address

**Watch debate** plays a 10-second opening address before the sitting. The visitor can pause, mute or skip it. Escape returns to the gallery. The Minister's grille follows the words “The House is now in session.” The camera follows the Minister's gaze to the cabinet, accelerates on the first clash and settles on the second. The cymbalist recoils for half a second before a half-second fade to black.

The embedded `preview/opening.mp3` combines an English synthetic voice, a latch, a servo and two cymbal hits. The recordings were generated with OpenAI Sound, processed and mixed offline. The opening uses the audio playback position to sample the existing hatch and cymbal clips. The doors start moving at 6.33 seconds. Contacts occur at 8.34 and 9 seconds. Keep these cues aligned when editing the clips or replacing the mix.

The scene pauses while hidden or while WebGL is unavailable. Reduced motion uses two stills. If playback is blocked or decoding fails, a local clock continues the captioned scene from the last displayed frame. No audio service is contacted by the gallery.

### Automatic replay

Open `index.html#debate` to bypass the address and start the five interventions from sitting 57. The chamber appears for three seconds before the question is displayed for five seconds. The speeches take 87 seconds. Use the timeline to seek, pause or replay the sitting. Escape or the close button returns to the manual gallery. Switching tabs suspends playback. Reduced motion keeps the subtitles and switches between still portraits.

The preview restages the recorded debate about the landing angle of buttered toast. The rehearsal addresses the Motion by office so the transcript works with any cast. The rehearsal has no narration. Choose **Watch debate** to enable gesture sounds. Mouth movements follow the duration of a speech.

- `debate/toast.ts` supplies the local transcript. Only `preview/example.ts` selects this fixture and its table prop. Opening the preview never requests new speeches.
- `debate/player.ts` computes the floor, subtitle and reaction from a single time in seconds. The 90-second ceiling applies to the speeches. Turn boundaries use the same cumulative rounding as the parliamentary record. The opening shot is separate. `debate/captions.ts` chooses breaks across each complete speech and weights reading time by words and characters.
- `direction/animation.ts` samples the exported clips at the current time. The same pose can be restored after a seek. The camera can show a listener while the subtitle continues to identify the member holding the floor.
- `preview/broadcast.ts` connects the player, cast, controls and captions. It shares the gallery’s rendering timer and releases the actors when the viewer exits.

### Animation profiles

Assign a profile alongside the mesh factory in `tools/export.mjs` and rebuild. The same profile can serve several members regardless of their office. Omitting a profile or an individual gesture selects the neutral version.

- `animation/seated.ts` supplies breathing, blinking and jaw articulation. Listening controls the neck over a 12-second loop. Speaking can override the head movement over 3.6 seconds. Indignation can move the head and either arm, with its duration set by the final key.
- `animation/personalities.ts` defines the variations. Whitmore surveys the benches before a measured shake of the head. Holloway nods impatiently and raises her protractor. Pritchard tilts her head and taps her pencil twice.
- Each key gives elapsed seconds and local pitch, yaw and roll in degrees. Start and finish each track at rest. Check hand clearance against the desk and props when assigning gestures to another mesh.

### Scene contract

- `stage.ts` defines the four office placements in metres, with Y up and local +Z facing forward. Each origin is on the floor beneath the seat or at the Minister's standing position. Bind performers by office, independently of their identity. The Speaker's floor is already elevated.
- `environment/` builds the architecture, seating, furniture, materials and lights. The workshop batches repeated static geometry. Keep movable objects outside those batches, as with the gavel. The cached sun shadow covers the static set. Moving actors will need their own shadow treatment.
- `direction/` defines the camera positions and transitions independently of the scene geometry. The preview also redraws during visible character motion, capped at 24 frames per second outside camera moves.
- `characters/rig.ts` defines a shared seated skeleton in centimetres. The mesh builder converts coordinates to metres. Each character owns its own skeleton instance, appearance and clothing. The model contains no chair, desk or gavel.
- `animation/` targets named joints on the shared rig. Listening runs alongside either foreground gesture. Keep new members compatible with the joint names and local axes.
- `tools/` bakes contact shading into vertex colours and exports the skinned member and clips. The offline files stay in `runtime/`.
- `preview/` hosts the local viewer. Its controls are independent of the parliamentary record. The public and rehearsal players share `preview/stage.ts`, the opening and the broadcast controls.
- `site/` adapts the public record to a complete sitting and supplies the model loader. It has no draw, rehearsal tools or sample content.
