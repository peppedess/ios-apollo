# iOS on Pixel 4 (flame) - working notes

Port of [ios-sweet](https://github.com/dipa-studio/ios-sweet) (XNU xnu-8796 + iPhone X iOS 16.7.16 userland on
a Redmi Note 10 Pro, SM7150) to the Pixel 4 (`flame`, SM8150). Read `docs/ios-sweet/NOTES.md`
for the history of ios-sweet's kernel patches (0001-0081); this file records what differs on flame.

What works now is in [README.md](README.md). [HANDOFF.md](HANDOFF.md) is the engineering log, newest
first: every boot, what broke and why. Paths under `work/`, `logs/`, `backup/`, `dtb/`, `stock/`,
`downloads/`, `images/` and `research/` in either file are local and not in git (see the README).

## Test loop (no buttons, no screen)

1. Phone in fastboot (`adb reboot bootloader` from TWRP).
2. `fastboot boot shim/out/shim-boot.img` (shim alone = probe; with a payload = XNU).
3. The shim sets the PM8150 PON reason to bootloader, so a reset lands in fastboot.
4. `fastboot boot downloads/twrp/twrp-3.7.1_12-0-flame.img`, then
   `tools/flame-log-pull.sh shim logs/X.txt` (and `xnu` for the XNU ring).
- `boot_a` holds TWRP (flashed 2026-10-19) so any reset without the PON reason boots TWRP
  (adb root), not Android. `boot_b` is stock. Restore everything with `images/.../flash-all.sh`.
- macOS asks "Allow accessory to connect?" the first time a new USB identity appears; until
  then `ioreg -p IOUSB` shows the phone `!registered`.

## Google ABL boot image rules (found the hard way)

`fastboot boot` fails with "Error verifying the received boot.img: ..." unless:
- the kernel is **LZ4 (frame) compressed** (uncompressed -> `Unsupported`),
- the Image header has **text_offset 0x80000** (0 -> `Invalid Parameter`),
- the image has an **AVB hash footer** (unsigned, algorithm NONE, padded to 64 MiB),
  `avbtool add_hash_footer --partition_size 67108864 --partition_name boot`.
Header v2, base 0, kernel 0x8000, ramdisk 0x1000000, tags 0x100, dtb 0x1f00000, page 4096,
stock `dtb` (two SM8150 base DTBs; ABL picks v2 and applies dtbo idx 11).
ABL loads the kernel at 0x80080000, the DTB at 0x84500000, the ramdisk at 0x84700000
(TWRP's 30 MB ramdisk went to 0xc0000000). max-download-size 256 MiB.

## Hardware facts (live FDT `dtb/live.dtb` + shim probe)

| | flame | (sweet) |
|---|---|---|
| CPU | 4x A55 (cpu0-3) + 3x A76 + 1x A76 prime, MPIDR 0x81000n00, MIDR 0x51df805e | 6+2 |
| RAM | <0x80000000 0x3cc00000>, <0xc0000000 0x140000000> (6 GB) | |
| GIC | GIC-600, GICD 0x17a00000, GICR 0x17a60000 stride 0x20000 | same |
| Timer | 19.2 MHz, vtimer INTID 19 | same |
| PSCI | 1.1 smc; CPU_ON, SYSTEM_RESET yes; RESET2, SYSTEM_SUSPEND no | |
| UFS | UFSHCI 3.0 @0x1d84000, LUN0 sda, userdata sda15 first 4K LBA 0x25e000, 0xc80ffb blocks | 2.1, same addr |
| Display | NT37280 cmd-mode DSC panel 1080x2280; ABL fb 0x9c400000 stride 4320 a8r8g8b8; CTL0, VIG0+VIG1 (540 each), LM0/1, DSC0/1, INTF1; **ABL enables INTF1 autorefresh** | video mode, 0x9c000000 1080x2400 |
| Touch | ST FTS (ftm5) on GENI SPI @0x890000 CS0, irq GPIO122, reset GPIO127, vdd L14A 1.8V, avdd L17A | Goodix I2C |
| Keys | power KPDPWR + vol- RESIN on PM8150 PON (SID0 0x800); vol+ PM8150 GPIO6 (SID0 0xc500), active low | vol+ PM6150L GPIO2 |
| PMIC arb | v5 @0xc440000, chnls 0xc600000, obs 0xe600000, cnfg 0xc40a000, EE 0, 512 APIDs | same |
| Reboot reason | PM8150 PON SOFT_RB_SPARE 0x88f bits [7:1] = 2 (bootloader) -> fastboot; Linux clears it to 0 before every reset; 0x10 (= WDT) at boot | IMEM ignored |
| Watchdog | APSS WDT 0x17c10000, 32765 Hz, ABL leaves it off; bite register 20 bits (~32 s max) | |
| USB | DWC3 @0xa600000, SNPS femto HS PHY 0x88e2000, QMP SS PHY 0x88e8000 | QUSB2 |
| ramoops | 0xa47ff000 (2 MB), alt 0xa49ff000 (TWRP /dev/access-ramoops) | |

DRAM partly survives resets (shim saw TWRP's kernel pointers at 0x100000000), but a marker
written to the alt ramoops region via /dev/access-ramoops did not survive reboot -> bootloader -> TWRP.

## Layout

- `shim/` flame shim (`build.sh`, Homebrew llvm + lld), `tools/` host tools, `phone/` code that runs in
  iOS on the phone (each directory has a `build.sh`; they use `work/userland/bin/ios-cc`)
- `xnu/patches/` ios-sweet 0001-0081 + flame patches from 0082
- `work/dxb/` blacktop darwin-xnu-build checkout; `work/dxb/xnu` is a git repo whose HEAD is
  "baseline + applied patches", new patches come from `git diff`
- Not for git: `backup/` (partition dumps, serials), `dtb/`, `stock/`, `downloads/` (TWRP,
  IPSW parts, AOSP tools), `work/`, `logs/`

## Flame patches

- 0082 IORPC.kernelContent: Xcode 16+ iig emits it; field added (kernel only) and set at the
  two user->kernel IOUserServer dispatch sites, as in newer XNU.
- 0083 flame basics: early console on the 0x9c400000 / 2280-row framebuffer (SWEET.h
  constants used by start.s, sweet_early.c, arm_vm_init.c), vol+ on PM8150 GPIO6, the Redmi
  touch driver off by default (sweettouch=1 forces it; it would vote L11C to 3.2 V), APSS
  watchdog keepalive in SweetPlatformExpert (flamewdt=0 off, flamereboot=N stop after N s).
- 0084 early framebuffer block mapped Device-GRE, not Normal-NC (no speculative reads into pil_slpi).
- 0085 ST FTS touch (ftm5) over GENI SPI; 0086 its HW clock gating + cpufreq for all 8 cores.
- 0087 fixed-rate vsync + fps stats. 0088 flame USB offsets.
- 0089 log timestamps, RAM mirror of the console ring, poke scripts; with 0090: USB through the apps SMMU
  the way ABL does it (own context bank, translation off) and the UDP command server.
- 0091 USB ARP fixes, TCP file server, `sync` command (0092-0093 included).
- 0094 /dev/pmem (physical memory and SCM calls for userland drivers), file server READ.
- 0095 the A640 core in the kernel, GPU present (frames scaled to fit by the GPU).
- 0096 SweetAccelerator (IOAcceleratorES for Metal, `sweetmtl=1`); 0097 its user client.
- 0098 panic logs into the persistent log ring. 0099 PM8150 RTC time of day (`sweetrtcoff`).
- 0100 clonefile copy fallback on HFS, tap/swipe commands (0101 included).
- 0102 RPMh ARC/VRM votes from userland (PMEM_RPMH). 0103 AMFI stand-in answers trust cache queries.
- 0104 planar IOSurfaces report summed bytes-per-row/element (blank Safari pages).
- 0105-0109 GPU: VA reuse, more page tables, perf vote (`sweetgpufreq`), recovery, async submit.
- 0110-0112 Apple continuous display corners (final: 0112, GPU scissored bands + CPU row masks).
- 0113 wait for a client's last fence before unmapping its memory.
- 0114 the AMFI policy answers dyld's policy query: @rpath frameworks of third-party apps load.
- 0115 v2 GPU user client (NativeAdreno ABI) for Turnip: GPU buffers from RAM XNU does not manage
  (no cacheable physmap alias), multi-IB submits, progress-based hang detection.
- 0116 `sweetmtl=2` selects SweetMetal2 (metal2vulkan + Turnip). 0117-0118 pool accounting, submit timing.
- 0119 present not waited for. 0120 per-process GPU stats, BCM (bus/DDR) votes over PMEM_RPMH.
- 0121 vsync notifications carry the refresh period (CA's frame deadlines were always past).
- 0122 DDR + memory NoC voted up at GPU start (`sweetddr`), GPU pool caps (`sweetgpucap`, `sweetgpureserve`).
- 0123 en0 + Apple80211 for wifid (ios-topaz 0900 + 0128, from HackiOS), the station over /dev/wlan to
  wland in userland.
- 0124 10-bit surfaces as BGRA only for WebContent (`sweetsurf10`); the joined network keeps its scan record.

## Redfin patches

Pixel 5 (`redfin`, SM7250 lito) on top of the sunfish series; plan and hardware map in
[docs/redfin/port-plan.md](docs/redfin/port-plan.md). Numbered 09xx (were 0150-0152 until
2026-10-24) so upstream's next sunfish patches (0150, 0151, ...) never share a number; they apply after
all upstream patches. Kernels "0151"/"0152" in the logs = 0901/0902.

- 0900 redfin basics: early framebuffer 0xa0000000 (SWEET.h), vol+ PM8150L GPIO5 (0xc400, SID 4),
  USB femto HS PHY at 0x088e3000 with the redfin param-override-seq, battery/charger reads on PM7250B
  (SID 2) and the SPMI read allowlist for it (RTC stays on SID 0).
- 0901 sec_ts touch (`bsd/dev/sweet_sects.c`, `sectouch=1`): Samsung S6SY79x on GENI SPI SE0 (0x880000),
  mode 3, TX-only/RX-only framing as sec_ts.c; L17A 3304 mV allowed in sweet_rpmh; RPMh cmd-db falls
  back to lito's fixed region 0x80860000; flame's FTS driver now off by default (its TLMM address is
  the GPU on lito).
- 0902 USB on lito: GCC USB clock offsets from gcc-lito.c (sleep 0xf018, utmi 0xf01c, cfg-noc 0xf07c,
  aggre 0xf080, aux 0xf054, clkref 0x8c010), DWC3 SMMU stream `USB_SID` 0xe0 (was 0x140); cpufreq-hw prime
  cluster 0x18327800 (boost = fewer cores than the cluster, as Linux); battery label PM7250B.
- 0903 upstream sunfish 0151's QUSB2 v2 init off by default (`sweetqusb=1` to force): redfin's HS PHY is
  the femto at 0x088e3000 and 0x088e2000 is its EUD register. Upstream 0150 (GPU pool skips wland's
  rmtfs buffer at 0xe1000000) applies to redfin unchanged: same pool range, same rmtfs address.
- 0904 Adreno 620 (`A6_GPU_ID` 620 in sweet_a6xx.h; 618/640 keep their values): lito addresses (GPU
  0x3d00000, GPUCC 0x3d90000, SMMU 0x3da0000, RSCC 0x3de0000), A650-family GMU (kgsl gmu_vma: DTCM at
  0x10004000, cache memory from a650_gmu.bin's PREALLOC_REQ blocks), RSC/PDC with cmd-db addresses,
  HFI v2 with 275/400/500/625 MHz and lito's BCMs, A620 hw_init (512 KB GMEM, UBWC 3 hbb 14, APRIV,
  a650_sqe.fw), a620_zap into 0x8bc15400, Mesa FD620 values for the present blit, Turnip device info
  0x06020000. GPU buffer pool skips kregistry_mem 0xc8000000 and the 0xe2000000 log trail.
- 0905 double-buffered GPU present (`sweetfbflip=1`, off by default): blit into the buffer not on screen
  (second one at 0xa0a00000 in the splash region), flip VIG0+VIG1 once the fence lands, never write the
  old buffer before the flip latched (as ios-sailfish 0164).
- 0906 panel brightness: DCS 0x51 (10-bit, 0x4..0x3ff) through DSI0's command DMA (0x0ae94000), packet at
  0xa2200000 in the splash region, sent from its own thread between autorefresh frames (topaz 0104/0107);
  CoreBrightness via IOMFBBrightnessLevel, plus AppleARMBacklight with `sweetbl=1` (digital dimming then
  runs too: opt-in while CA renders on the CPU). `sweetbl_dcs=0` disables it.
- 0907 DRV2624 vibration motor (`sweethaptic=1`; `=2` buzzes once when ready): I2C 0x5a on GENI SE9
  (0x98c000, sweet_touch.c's FIFO code), enable line PM7250B GPIO1 via the APPS SPMI channel, SE9 clocks
  and pins gpio46/47. `tools/flame-cmd.py 'v 200'` buzzes 200 ms. Not hooked to iOS yet.
- 0909 haptics: skip the halt check of the hardware-gated wrapper 1 s_ahb branch (r9 stopped there).
- 0908 a620 zap shader into 1 MB-aligned memory (b02's p_align; r8 failed PAS mem setup at 0x8bc15400 with
  0xffcfffba after GMU, HFI, GX and ME_INIT had all worked): `sweetzappa=PA`, 0xc8100000, then the DT region.
- 0910 no set/way D-cache clean on every idle WFI (sailfish 0180: idle CPU 133% -> 22%); AppleKeyStore
  says no passcode (lock state 0x6, sls 3) so coreduetd stops polling it; AKS logs 5 lines per selector.
- 0911 GIC SPIs for SWEET drivers (sailfish 0181: `sweet_spi_attach`, dispatched from sleh_irq); sec_ts on
  its attention interrupt (TLMM gpio9 -> summary SPI 208 = INTID 240) with a polling fallback;
  `sectouchirq=0` polls as before.
- 0912 vibration for iOS: sysctl `kern.sweet_haptic` (ms | strength << 16) queues a pulse;
  `sweetui=1` inserts /var/local/lib/SweetHaptics.dylib (phone/haptics) into SpringBoard and apps,
  mapping UIKit feedback generators and the vibrate sound onto it; `sweetenv=` from sailfish 0104/0163.
- 0913 network privileges from the iOS Sandbox's entitlement map (socket delegation, network statistics,
  NECP, global proc info) for the kernel, platform binaries and entitled processes. r11 showed WebKit
  networking, nsurlsessiond, trustd and mDNSResponder denied PRIV_NET_PRIVILEGED_SOCKET_DELEGATE, which
  makes necp_client_add refuse every connection they open for an app.
- 0914 `/dev/redwood-audio` + `/dev/redwood-haptic`, the kernel ends of HackiOS's RedwoodAudio.driver
  (phone/audio, MIT): iOS plays its haptics as waveforms on the Actuator audio device once the ADT has
  /product/haptics closed-loop (tools/mkadt.py now copies it from the D22 tree); each write's peak drives
  the DRV2624 (`sweet_haptic_drive`). Speaker frames are dropped until the ADSP path exists. Install the
  plug-in with tools/redfin-install-audio.sh; SweetHaptics.dylib (`sweetui=1`) is no longer needed.
  Works (r13c): the root also needs /Library/Audio/Plug-Ins/HAL/VirtualAudio.plugin back (sweet's image
  moved it to HAL.disabled; without a device it crashed mediaserverd) and a fresh MobileGestalt cache
  (it keeps "no haptics" from the first boot).
- 0915 the audio DSP (`adsp=1`, `adsp_step=N`): HackiOS's redwood_adsp.c with lito's DSP memory
  (0x89200000, 40 MB); firmware in /private/var/local/fw (Android's /vendor/firmware/adsp.*).
- 0918 flash LED as a flashlight (`sweettorch=1` look, `=2` usable, `=3` blink at 5 mA when ready): PM8150L
  qpnp-flash-led-v2 (SPMI SID 5, 0xd300) channels 0+1, torch mode as leds-qpnp-flash-v2.c; poke `t MA [MS]`,
  sysctl `kern.sweet_torch` 0..1000; <= `sweettorch_ma` (100, cap 200) per channel, <= `sweettorch_secs` (120).
- 0919 camera sensors (`sweetcam=1` look, `=2` poke `c N` probes sensor N, `=3` all three at boot): rear IMX363
  (CCI0 m0, 0x20), ultra-wide IMX481 (CCI0 m1, 0x34), front IMX355 (CCI1 m0, 0x34) powered up in their module files'
  order (SLG51000 LDOs over SE9 at 0x75 with Google's tuning, PM8150L GPIO 2/8, reset GPIO 23/25/21, MCLK from camcc
  at 19.2 MHz, titan top GDSC), chip ID register 0x0016 read by bit-banged I2C on the CCI pins. Needs sweethaptic=1.
- 0920 XNU's I/O map (osfmk/arm/io_map.c) 8 -> 32 MiB: ml_io_map() is KMA_NOFAIL and SWEET drivers never unmap;
  ~600 KB more (0919's first version) and every boot reset a few seconds later (r16a-r16e).
- 0921 camera capture, step 1 ("poke c 20", sweetcam=2): camcc PLL0 + Titan RCGs/branches, GCC camera AXI, mx.lvl
  vote, apps-SMMU bypass context bank for the IFE streams, CSID-lite test pattern -> IFE-lite RDI0 -> write master 0
  into a GPU-pool buffer (1600x1200 RAW10). HackiOS redwood_camera.c's sequence with lito's clocks; all undone after.
- 0922 camera capture, step 2 ("poke c 21 SENSOR MODE OPTIONS"): camcc PLL2 for the 24 MHz MCLK, the sensor's tables
  from /private/var/local/fw/camera-<sensor>.tab (tools/redfin-camtab.py; vendor data, phone only), CSIPHY v1.2.2
  D-PHY, CSID-lite RX -> RDI0 -> IFE-lite WM0. c 20/21 run on their own thread (pokes run on the thread that sends
  the log: r17a/r17b's c 20 went down with nothing logged).
- 0923 /dev/redwood-camera (sweetcamdev=1 with sweetcam=2): HackiOS cam=5's device for its camera_device.c in
  mediaserverd: frame header + RAW10 per read, EXPOSURE/SENSOR/FOCUS writes; sessions on stream_up(), three GPU-pool
  places, next address at each RDI0 SOF; sensors 1 back IMX363, 2 front IMX355, 3 ultra-wide IMX481; linear gain.
- 0924 Sandbox stand-in: extension issue (op 5) writes a token into libsystem_sandbox's buffer, consume (op 6) gives
  handle 1. tccd took the old ENOENT for a refusal: Camera.app's AVCaptureDeviceInput failed -11852, black preview.
  Also needed on the phone: MediaToolbox SubServerConfiguration.plist StartRecorderServer=true (capture servers).
- 0925 AppleCLCD DisplayPipePlaneBaseAlignment as { PlaneBaseAlignmentLinear = 64 } (a dictionary, as on an iPhone):
  VideoToolbox's FigGetAlignmentForIOSurfaceOutputToDisplayService took the number for one and mediaserverd died
  ("-[__NSCFNumber objectForKey:]") each time Camera.app's capture session started.
- 0926 /dev/redwood-camera: PMIC GPIO writes tried three times; a session whose sensor did not start is tried again
  (three failures in a row before EIO for the boot). r18d gave the device up after one gpio8 read-back of 0.
- 0927 IOSurface lock result: a plane's bytes per row also at +0x10 of its entry, where IOSurface.framework (16.7)
  reads it. Bi-planar surfaces had 0 bytes per row per plane: green photographs, black camera preview, VT -12902.
- 0928 SweetAccelerator: every refused v2 call logged (first 40 per client), refused imports/maps with details.
- 0929 the rear camera's lens: the IMX363 module's AF motor is driven by its OIS controller, an ON Semi LC898129
  (module file: actuator/OIS/EEPROM "lc898129dp", slave 0x3b, 16-bit registers, 32-bit data; live DT actuator@0/ois@0 on
  CCI 0 master 0 with VAF): status 0xF100 polled, servos on (0xF010 <- 7), position 0xF01A <- 0x20000 | code (codes
  400..725 for 0..1023 until the per-unit calibration is read; `sweetcam_af_inf`/`_mac`, `sweetcam_af=none|NAME`);
  FOCUS works, frames carry `focus` and LENS_MOVING; parked before VAF goes off. (0930 is kept for the calibration.)
- 0931 /dev/redwood-camera exposure contract: EXPOSURE.d digital gain (0x020e.., 256 = 1x), reserved[3] its range,
  reserved[4] fps x 1000; group hold from the "holdon"/"holdoff" tables; margin/black/analog cap from the table file's
  new "info" table (tools/redfin-camtab.py; old files keep 40/64/8x-16x); frames report the clamped values.
- 0932 /dev/redwood-camera modes: SENSOR.c class (auto/photo, video 16:9 >= 30 fps, video60) when b is ~0; the same
  sensor+mode again is a no-op, another mode of the streaming sensor switches without a power cycle, MODE_CHANGED on the
  first frame after; a failed select keeps the previous sensor; table files read once ("c 23" forgets them).
- 0933 flash for camera frames: sweet_torch_flash() with the PM8150L module's safety timer (<= 300 mA/channel,
  <= 100 ms; pre-flash at torch current <= 500 ms); FLASH lights at the SOF before the frame, off after its end,
  FLASH_LIT on the lit frames; SOF time in reserved[1]/[2].
- 0934 /dev/redwood-camera stop/fault hygiene: halt at a frame boundary, SMMU fault only for FSR & 0x800001fe, the
  write master's next place never read, read() waits <= 1 s (EAGAIN at close/SENSOR), 100 ms start debounce, 300 ms
  close linger.
- 0940 IOSurface rows: 0159's 64-byte rounding also for a one-plane surface given with plane info and for every plane of
  a planar surface (a plane whose rows grew is moved past the one before it; first 16 logged `SWEET SURF: 0940`):
  `sweetsurfplanar=0` leaves planes as asked, `sweetsurfalign=0` all of it. For Turnip's explicit layouts (pitchalign 6).
- 0941 render server GPU resilience: a GPU reset caused by another process's job is not reported to backboardd/SpringBoard
  (their device stays; the hung job's pid is logged; `sweetgpuspare=0` as before), their refused imports are tried again
  (4 x, 2-16 ms), refusals log both prepare() results.
- 0942 the `present:` line per 300-frame window: window ms and presents/s, per-frame clean/blit, put off / flips / late in
  the window, mode (single buffer / flip) and `sweetgpufreq`, totals in brackets.
- 0943 `SWEET FB: 5s: swaps N shown N dropped N | le11 a le18 b le26 c le35 d gt35 e | p50 X.X p95 Y.Y ms | blitq Q us fence F us | hz H` (always); `sweetfbx=` 0x1 TimingElements/SyncRate + GetBlock(0x40) + sel 77, 0x2 no dcache clean unless the surface's seed moved; `sweetfb_hz=90` = DCS 0x53 0x38 + 11.1 ms ticks; poke `p fc`, `p hz 60|90 [tc]`.
- 0944 `sweetfbx` 0x4 (off by default, needs the present thread): present at SwapEnd (2-deep queue, SwapEnd held <= 50 ms when full, put-off presents retried every 1 ms, landed 0905 flips flushed at once) and vsync ticks phased 0.5 ms after INTF1's TE (tear-check frame/line counters; `SWEET FB: tick phased:` x3, free-running if the counter stops).
- 0946 `sweetfbx` 0x8 (off by default): CPU present on the present thread (fit-scale nearest sample, 1125x2436 -> 1080x2339, corner mattes, source clean+invalidate; back buffer + flip with `sweetfbflip=1`), no wait behind the GPU ring; 0944 phasing falls back to INTF1 frame counter 0x0ac when the TE counter reads 0; stats line + `| vis V us cpu C us` (SwapEnd -> panel-visible, CPU copy); present thread bound to CPU6 while 0x8 (`sweetfbcpu=N`); poke `p fbx HEX` sets 0x2/0x4/0x8 live.
- 0945 touch stats (always): `SWEET SECTS: 5s: events N (moves M, batched B) rate R/s | dt p50/p95/max ms | gaps>20ms G | irq->dispatch p50/p95 us | wake p50/p95 us | per drain avg A max B (C us max) | x X` (sample time = attention IRQ) and `SWEET HID: real|swipe: moves N dt p5/p50/p95/max ms | gaps>20ms G | dispatch avg/max us` (HID timestamps iOS gets; 5 s or at lift after >= 10 moves). `sectouchx=` 0x1 HID timestamp = IRQ time + one move per finger per drain, 0x2 READ_ALL_EVENT for >= 3 queued, 0x4 read-only probe of 0x30/0x34, 0x8 touch thread priority 92.
- 0947 fit within 2 px takes the whole panel (row 2339 no longer flickers; GPU blit and CPU present); once fitted, swaps with no layer / the panel's own surface / not fittable keep the last frame instead of the crop copy (which flipped back to buffer 0: the CPU-present tearing). `SWEET FB: swap N (layers ..) kept the fitted frame` / `not fitted` x4.
- 0949 CPU present waits for the GPU fence submitted at the frame's SwapEnd (100 us sleeps, <= 50 ms) before reading it (it read half-rendered frames: black regions with a stepped edge); stats line + `gpuwait W us late L`.
- 0977 vsync pacing (`sweetpace=1`, poke `p pace 0|1`; default 0 = as before): while frames flow, a 90 Hz tick that finds CA still drawing (no SwapEnd since the last notification) is held and sent at that frame's SwapEnd, so CA (CA_FORCE_TIMER=1, starts frames only on type-5 notifications) is not quantised to 2-3 ticks per frame; a held tick no SwapEnd takes lapses to the next tick. Line `SWEET FB: pace 5s: held H at-swap A (U us before the next tick) lapsed L`.
- 0950 ADSP FastRPC (WS-D): sweet_adsp.c answers `fastrpcglink-apps-dsp` (64 x 0x64 intents) and `glink_ssr`;
  `/dev/redwood-fastrpc` (0600, one opener) carries 40-byte messages / 16-32-byte answers for phone/fastrpc/fastrpcd;
  ioctls FASTRPC_SMMU_IDENTITY (SID 0x1403-5 -> apps SMMU bank with translation off, logged `SWEET FASTRPC: SMMU:`)
  and FASTRPC_ALLOC (RAM < 4 GiB from the GPU pool, zeroed, 32 buffers kept; `SWEET FASTRPC: N bytes for the DSP at PA
  (GPU pool ...)`); `adsp=2` starts the DSP on the first open of the device (fastrpcd up first); `adsp_sleep=1` Android's other APPS SMP2P
  entries ("sleepstate" = 1, "rdbg" = 0); `adsp_qlog=1` IPCRTR datagrams/intents logged (`SWEET QLOG:`); `adsp_fastrpc=0` old way, `=2` log every message; poke `f 0` status, `f 1` DSP
  words + last words, `f 2` QRTR services/ports, `f 3 SID` identity, `f 5` SMMU faults (`f 9` help).
- 0951 pd-mapper (QMI 0x40, port 0x4001) in the ADSP's kernel QRTR: msm/adsp/{root,sensor,audio}_pd + avs/audio,
  instance 74; announced after the DSP's HELLO and to its lookups; PD failure reports logged (`SWEET PDMAP:`);
  `adsp_pdm=0` off; poke `f 4` announces again.
- 0956 `/dev/redwood-qrtr` (qol-plan 3.1): one QRTR port (0x5000+n) per open, {node, port, data} datagrams, ioctl
  QRTR_LOOKUP, DEL_CLIENT on close; sysctl `kern.sweet_adsp_services` ("svc:inst@node:port,...").
- 0952 speakers' path through the ADSP (`bsd/dev/sweet_sound.c`, HackiOS redwood_sound.c's APR layouts): `sound=1` LPASS
  core votes (AFE 0x100f4 blocks 3/4), LPI gpio6-9 func2, QUIN TDM clock 0x208 6.144 MHz + port 0x9040 (4 x 32-bit slots,
  mask 0x3; no group, as Android); `sound=2` + SMMU stream 0x1401 identity bank, ADM/ASM session 1, -30 dBFS tone with the
  amps off, path left up; `sndsecs` `sndlpi=0`; poke `a status|tone [MS]`. Default off.
- 0953 the two CS35L41 amps (`sweet_cs35l41.c`, SE9 via sweet_se9_xfer, ASP bypass, OTP trims, gain 17) + HackiOS guard
  (`sweet_guard.c`): `sound=3` tone audible at <= -20 dB vs Android, amps only while playing (off after 2 s);
  `sndbelow`, `sndgpio=1` (PMIC GPIO resets: PM8150L GPIO11 left, PM7250B GPIO11 right; allow-listed SPMI writes);
  poke `a gain DB|off|on`.
- 0954 `/dev/redwood-audio` -> ring -> ASM (`sound=4`): `redwood_audio_set_sink()`/`redwood_audio_volume()` in
  sweet_audio.c, iOS volume added to `sndbelow`, `sndgain` (guard gain, default 12 dB), amps gated after 2 s of silence.
- 0955 microphones (`sweet_mic.c`, `mic=1`): ALC5513 (rt5514, plain TDM mode) on SE7 0x57, reset TLMM 91, PRI TDM TLMM
  49-52, AFE 0x9001 (8 x 32, mask 1), ADM record + ASM session 2 reads, `/dev/redwood-mic` per the plug-in ABI;
  `micgain`; poke `a mic SECS` -> `SWEET MIC: files read /dev/pmem PA LEN`.
- 0960 TSENS temperatures (bsd/dev/sweet_thermal.c, read only): `SWEET THERMAL:` every 5 s (silver = hottest A55,
  gold = sensors 9/11, prime = 10/12, cpuss, gpu, ddr, camera, npu, aoss), sysctl `kern.sweet_temp_*` (deci-degC);
  once at 20 s the PM7250B charger/QG/SDAM registers (`SWEET BATTERY: boot regs ...` + decoded FCC/FV/JEITA/WD line);
  SPMI read allow-list + 0x15/0x16/0xb1. `sweettherm=0` off.
- 0961 cpufreq readback: tables parsed the Linux way (`~` skip, `*` boost rows), the old boot selection kept for
  `flamecpufreq=0/1/N`; `SWEET CPUFREQ: busy ...` every 5 s (per-CPU busy % from recount idle time via
  sched_prim.c `sweet_cpu_idle_abs()`, perf-state readback, cycle-counter MHz, LMh ceiling); command server
  `w stat|freq DOM IDX|table|gov|chg` (sweet_poke.c hands "w WORD" to sweet_power_cmd; "w ADDR VAL" unchanged).
- 0962 `sweetbig=2`: foreground threads try CPU6 (gold) first, CPU7 (prime) only while CPU6 is busy (1 = old order,
  default). tools/mkadt.py: redfin clock values (1804.8/2208/2400 MHz); cluster-type stays 0 (no AMP in this kernel).
- 0963 DVFS governor, `flamecpufreq=2` (default 1 = pinned max as before): 30 ms per-domain tick, util = busiest CPU of
  the domain, target = cur * util / 80 % (x2 at >= 95 %), lowest valid row above it; up at once, down after 3 ticks;
  silver floor 1.1 GHz; perf-state writes only. `w gov 0|1 [MS]`; `w freq` takes a domain out until `w gov 1`.
- 0964 thermal caps (sweet_thermal.c, 1 s sampling): hot = max(gold, prime, cpuss, camera); level 1 > 75 C (gold/prime
  <= 1.8 GHz), 2 > 85 C (gold/prime 1.2, silver 1.5 GHz, GPU level 2), 3 > 100 C (gold/prime lowest row, silver 1.0 GHz,
  GPU 1), each released 10 C lower, logged once per change. `sweettcap` bit 0 CPU (default 1), bit 1 GPU (runtime GMU
  HFI perf vote via sweet_gpu_level_cap()/a6_perf_vote(), off by default), 0 = log only. `w cap N|auto`, `w gpu N`.
- 0965 PSCI idle, `sweetidle=1` (default off): CPUs 1-7 call PSCI CPU_SUSPEND 0x40000003 (lpm "pc"; never the
  notify-rpm cluster states) instead of WFI when the next timer is beyond 1774/2207 us; resume via resume_idle_cpu ->
  arm_init_idle_cpu + sweet_idle_resume() (GIC ICC regs, timer re-arm). Broadcast wake = arm,armv7-timer-mem frame 0
  (0x17c21000, SPI 8 on CPU0) armed at the earliest sleeper deadline minus exit latency, IPIs the sleepers. Probes
  PSCI_FEATURES first; a PSCI error turns it off. `SWEET IDLE:` at boot; counters in the `SWEET CPUFREQ:` line.
- 0966 battery: 4000 mAh, 5 s poll, SOC seeded from QG SDAM 0xb147 (if 0xb146 valid and within 15 % of the voltage
  estimate) then coulomb-counted from QG LAST_ADC_I with a 0.2 %/poll pull to the voltage estimate at |I| < 100 mA;
  1 %/poll slew; IsCharging = I > +50 mA; Temperature from the JEITA zone (0x100d). `SWEET BATTERY: SOC seeded ...`.
- 0967 SPMI write path (sweet_spmi_write): APID channel EXT_WRITEL (Linux pmic-arb v5), owner EE 0 checked, only SID 2
  0x1061/0x1070/0x1341/0x1342/0x1365/0x1366/0x1370, read back + `SWEET CHG: write ...`; nothing unless `sweetchg=1`.
  `w chg wr ADDR VAL`.
- 0968 charger policy (bsd/dev/sweet_charger.c, every 5 s after the 20 s register dump): DCP/CDP/Rp1.5 -> 1500 mA,
  Rp3.0 -> 2000 mA ICL in HC mode (0x1370, 0x1366.0=1, 0x1342.0=0, 0x1365.4=1), FCC 2000 mA (1000 when JEITA soft or
  SMB die over bound), FV lowered to 4.45 V only if higher; SDP/float left to the hardware; dry run unless `sweetchg=1`;
  `sweetchgpol=0` off; <= 200 writes/boot. `w chg` (decoded state), `w chg apsd`, `w chg pol 0|1`.
- 0969 USB `ud_thread`: 10 ms polls after 200 quiet 1 ms polls (no event, no TX in flight), 1 ms again on the next event;
  `sweetudpoll=1` = always 1 ms.
- 0970 big-core governor + boost (default off): `sweetgov=XXYY` (e.g. 4060) gold/prime up >= XX % busy, top >= YY %, down one step/tick after 100 ms hold under XX-10 %; touch (SweetHID down/move) and SwapEnds < 50 ms apart hold >= `sweetboost=MHZ` (1800) for `sweetboostms=MS` (200); 0964 caps stay the ceiling; `SWEET GOV: 5s: boosts N capped N | gold MHz:ms .. | prime ..`; poke `w boost 0|1` (needs the governor, `w gov 1` / flamecpufreq=2).
- 0971 sensor HID services `SweetHIDAccel/Gyro/ALS/Prox/Compass/Pressure/Orientation` (SweetHID.cpp; usage pairs 0xff00/3,
  9, 4, 8, 0xa from IOHIDFamily-1035.70.7's AppleHIDUsageTables.h, filled in; pressure 0x20/0x31, orientation 0x20/0x8a
  with DeviceOrientationUsage 0x64 + UIDeviceOrientation, which locationd's CLOrientationNotifier matches/accepts):
  every open, user client (pid), copyEvent type and setProperties key/value logged `SWEET MOTION:`, ReportInterval kept;
  `sweetmotion=MASK` (default 0x77 = all but prox, which crash-looped backboardd; 0x7f all;
  0x100 = Transport "SPU"; 0x200 = neutral copyEvent answers on every service; ALS and prox always give one);
  user-space property reads logged.
- 0972 `/dev/redwood-motion` (sensd's samples, qol-plan §3.3; read() = status, ioctl MOTION_GET_WANT) and `poke m`
  (`m fake accel|gyro|als|prox|compass|pressure|orient [V..]`, `m rot N`, `m stop|secs|status|log|knob|knobs`):
  bsd/dev/sweet_motion.c.
- 0978 CPU present maps the source surface copyback-cacheable (kernelAddress() is write-combined = uncached for non-IOBMD surfaces: 41 ms vs 4.3 ms copies on r36a); last 4 maps kept.
- 0980 Bluetooth probe logging (`sweetbtlog=1`, off by default): every kernel-control `CTLIOCGINFO` name, every failing
  open() of /dev bt*/uart*/cu.*/*bluetooth* nodes (`SWEET BTLOG:`, 300 each), and the sweetiolog IOKit trace (`IOK name:`,
  1000 lines) on bluetoothd, BlueTool, wirelessproxd, bluetoothuserd, BTLEServer.
- 0981 /dev/btuart (`btuart=1`, no node by default): WCN3998 HCI UART on QUP0 SE5 (0x894000, SPI 606 via 0911) for
  phone/bt/btd: GENI FIFO mode, RTS/CTS, 16 KiB RX ring, baud/flow/drain/flush/timeout/stats ioctls; ENXIO without
  XBL-loaded UART firmware; `btuartos=16|32`; poke `b 0` state, `b 1` HCI version, `b 2` QCA EDL version.
- (no patch) `phone/fastrpc/fastrpcd` (WS-D, GPL-3.0+, hexagonrpcd port): attaches to the ADSP sensors PD over
  `/dev/redwood-fastrpc` (buffers FASTRPC_ALLOC + /dev/pmem, Android adsprpc layout, session 3) and serves its
  apps_std file calls from `/private/var/local/hexagon` (tools/redfin-install-hexagon-wsl.sh); launchd job
  `org.iosonpixel.fastrpcd`, log `/var/local/fastrpcd.log`, exit 3 when the DSP goes; `-v`, `--mmap-method 2|4`.
- 0957 poke `a gain N` (or `-N`): N dB under Android's level; hard cap 6 dB under (ASP bypass, no protection firmware)
  for sound=3 and 4, also for `sndbelow`.
- 0958 CS35L41 lazy re-probe: an amp that missed the boot probe (r29b 0x40 NO ANSWER) is reset+probed+configured again at the next ON (watcher thread, >= 10 s apart, <= 20/boot); `poke a probe` forces it; boot failure logs the SE9 state; log labels 0x40 = top, 0x41 = bottom (routing unchanged)
- 0982 stand-in Bluetooth nubs + AppleOLYHAL (`sweetbtnub` bitmask: 1 "bluetooth", 2 "marconi-bt", 4 AppleOLYHAL;
  off by default): SweetBTNub services for bluetoothd's IONameMatch notifications carrying the D22 bluetooth-node
  properties (transport-encoding 3, 3 Mbaud, vendor/product/profiles/coex, compatible "bluetooth,n88"); AppleOLYHAL
  is an empty IOService for BlueTool's IOProviderClass match. Property reads logged found/MISSING, user-client
  requests refused + logged, setProperties keys logged (`SWEET BTNUB:`).
- 1010 (was ws-q-bt's 0983) Bluetooth bridge (`btbridge=1`, no nodes by default): /dev/cu.bluetooth + /dev/uart.bluetooth (one H4 pipe
  bluetoothd opens) <-> /dev/btbridge (btd --bridge) + dummy /dev/btwake. Two 16 KiB rings, blocking/O_NONBLOCK/
  select; btd forwards standard HCI to the WCN3998 and fakes/logs vendor 0xFC__ commands (`SWEET BTBR:`, btd `BTD BRIDGE:`).
- 0973 AppleARMBacklight publishes the panel's nits for CoreBrightness (MinNits/MaxNits/MaxNitsPanel,
- 0984 vsync pacing modes, `p pace N [MIN_US]` / `sweetpace=N sweetpace_min=US` (N & 7: 0 as before, 1 0977 hold, 2 extra tick at each SwapEnd, 3 tick at max(SwapEnd, last + MIN), 4 quiet with a 100 ms watchdog for a CA on its own clock; +16 early ticks only while the 0944 swap queue is empty; MIN 8000 us). Line `SWEET FB: pace 5s: held .. at-swap .. lapsed .. | early E skipped S gated G dog D | pace N min M`.
- 0987 swap-complete ticks + swap trace, `p swapdone [MASK|trace]` / `sweetswapdone=MASK` (1: a type-5 tick when a frame's present is done: blit fence landed, CPU copy done, scanout latched, at least sweetpace_min after the last tick; 2: the next 256 IOMFB/submit events with thread ids as `SWEET SWAPTRACE` lines). CA only ever enables notification type 5 and learns swap completion from SwapWait, so there is no other swap-complete channel. Default 0.
- 0988 `sweetgputs=1`: a submit's end stamp by CP_EVENT_WRITE RB_DONE_TS | TIMESTAMP and its start = max(own stamp, previous end): accurate 5 s `GPU busy` without the 0157 WFI (CP_REG_TO_MEM stamps time the CP, not the GPU). Default 0.
- 0992 sampling profiler for one process, `p prof start NAME|PID [HZ [SECS [DEPTH [WAITHZ]]]]` (8 MiB buffer read over /dev/pmem by tools-claude/sweet-prof.py), plus `p disp` and `p phase`.
- 0994 kdebug frame-trace events, class DBG_DRIVERS subclass 0xF5 (0x06F5xxxx; codes in iokit/Kernel/arm/SweetTrace.h): vsync tick/notification/notify result, IOMFB external methods START/END, swap path, present, shown, swap done, scanout queue/flip/latch/back pressure, GPU submit/gate/fence stamps/waits/clock calibration, SweetAccelerator v2 methods, touch. Only while kdebug is enabled (phone/tools/sweettrace, tools-claude/sweet-trace.py); no boot-arg.
- 0995 vsync tick precision, all off by default (boot-arg sweetvsync=MASK sweetvsync_lead=US, poke `p vsync [MASK [LEAD_US]]`): 1 the tick timer without kernel timer-coalescing slop (IOTimerEventSource kIOTimeOptionsSweetCritical -> THREAD_CALL_DELAY_SYS_CRITICAL; ticks came 0.7-1.5 ms after the edge, not 0.5), 2 0946's calibration keeps its tick (17-20 ticks per 8 s were lost: the calibration tick ran after its edge and polled a whole period), 4 notifications carry the measured period; LEAD = tick after the edge (default 500 us). sweetfb_refresh=1|NS / `p vsync refresh [NS]`: IOMFBDisplayRefresh.displayMinRefreshInterval (2^-32 s), CA's heartbeat source without CA_HEARTBEAT_RATE. Boot shortcut (the cmdline has 8 characters left): sweetfbx 0x10 = sweetvsync 3, 0x20 = sweetfb_refresh=1. Analysis: `sweet-trace.py --pace`.
- 0996 direct scanout tribuf, off by default (poke `p scanout tribuf 0|1`, boot sweetfbx 0x40): SwapWait calls with 0x80000000 in scalar 1 (CA's can_update_ poll) answer kIOReturnBusy while the swap is queued/flipping, 0 once it or a later one is latched, dropped or late (100 ms cap); at chain depth 3 the swapper's submits wait for K-1 on screen, not K. Aim: CA keeps K-1's surface until K is latched and takes a 3rd one (needs CA's swap ring of 3; with a ring of 2 CA would wait instead). 5 s line `SCANOUT 5s tribuf` (polls busy/done/stale, gate at K-1, short = depth below the gate's, chain).
- 0997 file server (TCP 2223) socket timeouts: SO_RCVTIMEO/SO_SNDTIMEO 15 s per accepted connection (one server thread with blocking calls: a quiet peer wedged it, later connects sat in the backlog -> "timeout at the header read" on r41a/r46a while ssh/pokes/log worked); `p fs` logs its state (state, request, connections, timeouts, last err, bytes), `p fs reset` shuts the current connection down.
- 0998 IOMFBDisplayRefresh as a variable-refresh display, off by default (boot sweetfbx 0x80 = vrr 3 + sweetfb_refresh=1; poke `p vsync vrr N [STEP_NS]`, then restart backboardd): adds displayMaxRefreshInterval = N periods and displayRefreshStep (default one period), each with a ...MachTime twin, to 0995's displayMinRefreshInterval, the key set the A15 DCP firmware publishes (IOMobileFramebuffer::setDisplayRefreshProperties, iOS 16.7.2). Experiment: UIKit's settle animations run at 30 Hz on the 90 Hz heartbeat. Result (r53a, 2026-10-28): no effect; iOS 16.7 QuartzCore reads only displayMinRefreshInterval (no max/step strings), dead lead.
- 0999 boot sweetfbx 0x100 (default off): 0912's UI-process insertion (SpringBoard, /Applications, containers) also takes /var/local/lib/SweetFPS.dylib (phone/fps, built from phone/haptics/build.sh) when present, colon-joined with SweetHaptics under sweetui=1, plus SWEET_FPS=2 unless set: CADisplayLink requests in [46, 90) fps become 90. Why: QuartzCore maps fps to a heartbeat frame interval n = round(1 / (heartbeat_period * fps)) (0x1882e5038), so UIKit's 60 fps settle animations / scroll deceleration get interval 2 on the 90 Hz heartbeat (45 Hz, 1-or-3-vsync jitter in traces).
  HardwareAccessibleMin/MaxNits, user-accessible-max-nits, digital-dimming-min-nits, brightness-nits(-cap),
  DisplayPanel/ProductLuminanceMin/Mid/Max: 2..500, integer nits; 500 nits <-> level 1023): `sweetnits=0` off.
  `tools/mkadt.py --backlight` (opt-in) also copies D22AP's /backlight node with max-nit-value/LmaxProduct = 500.
- 1011 (was ws-q-bt's 0990) Sandbox op 4 (container path of a pid) answered: `bsd/kern/redfin_sandbox_container.c` returns the target's
  `CFFIXED_USER_HOME=` from the strings exec left at the top of its user stack (as sysctl_procargsx reads them), so
  PlugInKit's `-[PKService checkEnvironment:]` stops killing every .appex ("plugin has invalid sandbox or container:
  error 2 path ?"; 0050/0924 answered ENOENT). No variable = ENOENT as before; `sweetcontainer=0` = always ENOENT.
  Logs `SWEET SANDBOX: container <caller>[pid] asks for <target>[pid]: "<path>"` / `none (no CFFIXED_USER_HOME,
  argslen N)` / `error N`, once per pid, 300 lines at most. Code: HackiOS `kern_minimac.c`
  `minisandbox_container_path` (APSL 2.0) via ios-topaz 0936 (same code, topaz's 0149 weak hook not needed: 0050 calls it
  directly), plus bounds checks and the log. If a pid logs `none`, pkd/RunningBoard did not set CFFIXED_USER_HOME.
- 1012 = Yofuness/ios-flame sunfish 0188 (apple80211 auto-join diagnostics: log caps, 60 s summary, scan elements, set 383 dump).
- 1013 = sunfish 0193: COUNTRY_CODE (51) get/set kept in the kernel, set 383 taken (`sweetwifiacc=0` refuses both, as before).
- 1014 Wi-Fi signal for wifid: wland's FW_RSSI (joined network's signal every 2-10 s) feeds RSSI/CURRENT_NETWORK; NOISE 17
  (-95), RATE 8, PHY_MODE 14, MCS 57 answered; while joined a timer posts the signal (`sweetwifilqm=` / sysctl
  `kern.sweet_wifi_lqm`: 1 LINK_QUALITY 17, 2 RSSI_CHANGED 39, 4 LINK_CHANGED again, 8 snr/noise in LINK_CHANGED;
  default 9; `kern.sweet_wifi_rssi` last told); a link wland made by itself posts SSID/BSSID/LINK (`sweetwifilink=0` off).
  `SWEET WIFI: signal` lines. wland (same branch): re-auth when the AP kicks a stale association (reason 8, the
  first auto-join after a reboot), 2 retries of a failed wifid join, uptime-stamped wland.log.
- 1015 kernel control `com.apple.uart.bluetooth` on the BT bridge (with `btbridge=1`; `btbridge=3` nodes only): iOS 16
  bluetoothd/BlueTool use a PF_SYSTEM control, not a tty (ios-asteroids docs/BT_IOS_TRANSPORT.md). Client bytes -> h2b
  (btd), btd's -> the socket; termios get/set kept and logged (`SWEET BTBR: kernel control ...`). Needs bluetoothd's
  `BT_HCI_TRANSPORT=H4BC:POSIX:com.apple.uart.bluetooth,3000000` (tools-claude/bt-launchd.py --transport). Userland:
  phone/bt/bluetool.c (BlueTool stand-in: every request result 0 after btd is up; `--bluetool`), btd bridge HCI compat
  (vendor answers carry the sub-opcode, Unknown Command / LE Command Disallowed -> success; `--bridge-raw` off).
- 1100 apollo-basics: early FB 0x9c000000 1080x2400 (kona splash, video-mode j3s), vol+ PM8150 GPIO6 (SID 0, 0xc500), panel height 2400 in touch/GPU, GPU FB PA
- 1101 apollo-bsd-init-trace: bsd_init's own step messages on (printf, so they reach the RAM mirror the shim's RAMSHOW reads) to find where k1/k1b stop after AppleCLCD
- 1102 apollo-pe-rtc-trace: trace in the platform expert start; boot-arg sweetrtc=0 skips the PM8150 RTC read; first SPMI read of each peripheral logs its APID/owner (k1d stops after bsd_init: calling IOKitInitializeTime, which waits for IORTC)
- 1103 apollo-spmi-ee-owner: SPMI reads refuse APIDs owned by another EE (kona: PM8150 RTC = APID 2, EE 1; its observer read never completed and stalled bsd_init in IOKitInitializeTime); sweetspmiee=1 restores; sweetrtc=0 also disables sweet_rtc_read
- 1104 apollo-splash-buffers: the backlight DCS packet (0x9e200000), MDP test pattern and scanout carve-out (0x9d400000) move into kona's cont_splash_region 0x9c000000+0x2300000 (redfin addresses 0xa2200000/0xa1400000 lie outside it; the DSI DMA read of 0xa2200000 reset the phone seconds after AppleCLCD; sweetbl_dcs=0 avoids it on older kernels)
- 1105 apollo-cpufreq-off: flamecpufreq=0 returns before mapping cpufreq-hw (lito 0x18323000/0x18325800/0x18327800 + LMh); reading them on kona reset the phone right after "SWEET UFS: userdata" (k1j). kona: qcom,cpufreq-hw-epss 0x18591000/0x18592000/0x18593000, still to port
- 1106 apollo-sweettime: without a readable PM8150 RTC, getGMTTimeOfDay = boot-arg sweettime (UNIX s, set when the boot image is built) + uptime, and IORTC is published (no 30 s wait in IOKitInitializeTime)
- 1107 apollo-nvt-touch: bsd/dev/apollo_nvt.c, Novatek NT36675 TDDI touch on GENI SPI SE4 (0x990000, pins 8-11 qup4, reset GPIO 38, edge latch on GPIO 39): host firmware download (hw CRC) from ADT /arm-io/nvt-touch firmware (mkadt --nvtfw, Xiaomi file from vendor/firmware, not in git), then 10-slot reports to SweetHID; nvttouch=1, nvtlog=1, nvtpoll=MS
- 1108 apollo-nvt-selfload: LineageOS has no NT36675 firmware file (not in vendor/odm/kernel): the TDDI self-loads it from the panel flash after the bootloader reset, so the driver waits for reset state >= 0xa0 first and downloads only if that fails and the ADT has a firmware
- 1109 apollo-nvt-noreset: k3 found the IC (chip id 0e 00 00 72 66 03) but after the bootloader reset no firmware started (reset state 0x2f) and none exists on the phone; nvtreset=0 reads the IC untouched, as ABL/the panel power-up left it
- 1110 apollo-a650: kona Adreno 650 on the A620 path: chipid 0x06050002, a650_zap at 0x8681a000, OPP 305/400/490/587, GMEM 1.125 MB, hang 0xcfffff, PC_DBG_ECO 0x300000, UBWC hbb16/mode4, 3 CCUs, PC/VFD power 2; tools/apollo-k1.sh GPUFW=DIR adds --gpufw
- 1111 apollo-nvt-always-download: with ADT firmware the NT36675 is always host-downloaded (k5a warm reboot: stale SRAM firmware, fw info broken, one stuck finger blocking touch); nvtkeep=1 keeps a running one
- 1112 apollo-turnip-a650: v2 GetDeviceInfo reports FD650 (chip 0x06050002, GMEM 0x120000, hbb 16, UBWC 3) and model "Adreno 650"; k6a gave Turnip FD620 and backboardd stalled after 6 frames (black screen)
- 1113 apollo-a650-macrotile: RBBM_NC_MODE_CNTL = 1 and Turnip macrotile_mode 1 (Linux A650 family); k6b rendered with noise in every UBWC texture
- 1114 apollo-a650-redfin-swizzle: back to redfin's swizzle (hbb 14, macrotile 0) on GPU and Turnip, plus a readback log of the NC_MODE registers; k6c (8-channel) was noise everywhere, text gone too
- 1115 apollo-gmem-override: boot-arg sweetgmemkb=N (64..1152) sets the GMEM size Turnip is told (default 1152 KB)
- 1116 apollo-cpufreq-epss: sweet_cpufreq.c on kona's qcom,cpufreq-hw-epss (0x18591000/2000/3000, 4+3+1 CPUs, LUT 0x100 row 4, perf 0x320, cycles 0x3c4, no LMh); test with flamecpufreq=1
- 1117 apollo-ucgmem: boot-arg sweetucgmem=0 clears UCHE_GMEM_RANGE_MIN/MAX (Linux skips them on the A650 family); GMEM test
- 1118 apollo-wled: boot-arg sweetwled=1: the framebuffer's brightness thread drives the PM8150L WLED5 (SID 5, sink 0xd900: MOD_A/B brightness 0x51-0x52/0x61-0x62, sync 0x65) over SPMI instead of DCS 0x51; sweet_wled_probe() logs the module state; SPMI reads/writes allow SID 5 0xd8/0xd9
- 1119 apollo-wled-regs: WLED5 brightness LSB/MSB are 0x53/0x54 (B 0x63/0x64; 0x51 SRC_SEL, 0x52 WIDTH_SEL, which 1118 wrote by mistake: read back unchanged), sync 0 then bit (Linux), probe logs the source (3 = external PWM); sweetwledtest=N sets a level at boot; brightness logs 40 lines
- 1120 apollo-wledfix: boot-arg sweetwledfix=N (1..1023) holds the WLED at N whatever CoreBrightness asks (it sends its minimum at boot and nothing for the slider on apollo)
- 1121 apollo-pcie: bsd/dev/apollo_pcie.c, boot-arg sweetpcie=1 (sweetpciestep=1..5 stops early): RPMh rails (ldoa5/ldoa9 for the RC, smpa4/a6/f2/a5/c8 for the QCA6390), WLAN_EN GPIO 20, PERST# 79, GDSC + GCC clocks + BCRs, PARF init_2_7_0, the DT PHY sequence, RC config, LTSSM, CFG0 read of 1:0.0 (want 17cb:1101). Wi-Fi phase 1 (docs/apollo/wifi-plan.md)
- 1122 apollo-pcie-clkref-smps: k12a showed SMPS votes refused (kona cmd-db lists smpa4/a5/a6/c8 twice at one address; sweet_rpmh now treats same-address duplicates as one) and PHY NOT READY (status 0x69): enable gcc_pcie_wifi_clkref_en 0x8c004 and gcc_pcie_phy_aux_clk 0x6f004, log PHY COM/PCS state. smpf2 dropped: the apollo dtbo puts vdd-wlan-dig on pm8150 S6.
- 1123 apollo-mhi-probe: Wi-Fi phase 2a (sweetpciestep>=7): iATU region 1 MEM 0x60300000-0x63ffffff 1:1, RC bridge memory window, QCA6390 BAR0 sized and placed, then a read-only dump of the MHI registers (version, BHI/BHIe offsets, MHI state) and BHI (execution environment, status, serial, hw id). Writes nothing to the chip beyond BAR0 and its command register.
- 1124 apollo-bhi-sbl: Wi-Fi phase 2b (sweetpciestep>=8, default): amss20.bin from /chosen/wlanfw (mkpayload --wlanfw, apollo-k1.sh WLANFW=DIR); first 512 KiB copied to contiguous memory below 4 GiB, BHI IMGADDR/IMGSIZE/IMGTXDB, poll BHI status, then 3 s of EE/MHI state changes (want PBL -> SBL).
- 1125 apollo-bhi-lowmem: k12d: kmem_alloc_contig below 4 GiB fails (XNU manages only RAM from 0x100000000, mkadt --highmem). The SBL goes into the Android DT pil_wlan_fw_region 0x86700000 (1 MiB, WCN39xx PIL, unused with QCA6390), mapped with ml_io_map, written by words and read back.
- 1126 apollo-wlan-smmu: k12e: SBL written at 0x86700000 (readback OK) but the PBL answered BHI ERROR (status 0xffffffff, ERRCODE 0xef128100, dbg = the address and size it was given), EE stays PBL: its DMA read fails. The DT iommu-map sends RID 0x100 (the QCA6390) to apps SMMU stream 0x1c01; route 0x1c00/0x1c01 (SMR mask 1) through a free context bank with translation off (as sweet_adsp.c fastrpc_smmu_identity), log sCR0/USFCFG and global/bank faults before and after BHI.
- 1127 apollo-wlan-smr: k12f: sCR0 0x2e0406 (USFCFG 1), 87 SMRs, 74 banks; CB6 set up, but SMR5 read back 0 after the write (S2CR kept 6): no global fault seen, BHI the same error. Try free SMRs from the top down, keep the first that reads back the value, undo refused ones.
- 1128 apollo-pcie-sid: k12g: all 16 free SMRs tried read back 0 (hung later at 27 s, into fastboot); global FSR still 0. Linux sm8250 (ops_1_9_0) fills the PARF BDF-to-SID hash table (0x2000, crc8 poly 7 of the big-endian BDF): BDF 0 -> 0x1c00 (hash 0), 0x100 -> 0x1c01 (hash 21); we never did. Do it after PARF init; list the valid SMRs; only two SMR tries.
- 1129 apollo-pcie-late: k12h left no log at all (the pulled log was still k12g's) and ended in fastboot: it died before the first UFS log flush. The PCIe thread now starts after sweetpciedelay seconds (default 20) and sleeps 2.5 s (one flush) before the PARF SID table read/clear, the SMMU setup and BHI, so the last line says which step kills it.
- 1130 apollo-wlan-smr-linux: k12i (no crash with the late start): PARF SID table held garbage (0x409ca06, 0xcfd7f7c1) before we set it; ABL left 5 valid SMRs (0x4a0, 0xc0, 0x4e0, 0xe0, 0x820/0x402); masked writes to SMR86/85 still read 0; BHI the same error. Try SMRs the way Linux writes them: one per SID (0x1c01, 0x1c00), mask 0, lowest free index.
- 1131 apollo-mhi-host: Wi-Fi phase 2c (sweetpciestep>=9, default), after BHI success: the whole amss20.bin in 512 KiB segments + BHIe vector table, MHI contexts (128 channels disabled, event rings 32/256, command ring 128) in one GPU-pool block below 4 GiB (sweet_gpu_pool_alloc, identity stream); mhi_ready_state_transition (RESET clear, READY), init_mmio (CCABAP/ECABAP/CRCBAP, base 0 limit 4 GiB-1, NER 2), event ring doorbells, M0; wake doorbell once in M0; on EE SBL (register or event) BHIe; log every event of ring 0 and the EE/MHI state until AMSS (mission mode) or 8 s. Linux 6.12 drivers/bus/mhi/host + ath11k_mhi_config_qca6390.
- 1132 apollo-ath11k-swreset: k12k: BHI "success" (ERRCODE 0) but no MHI READY in 2 s, EE stays PBL. Before BHI do what ath11k_pci_power_up does for the QCA6390 (ath11k_pci_sw_reset(power_on)): device-side LTSSM 0x111 and hot reset bit, clear all PCIe interrupts, WLAON_QFPROM_PWR_CTRL VDD4BLOW off, fix_l1ss (SYSCLK_EN_SEL, OSC_DTCT_CONFIG1/2/4 of qca6390_regs), WARM_SW_ENTRY 0 + read-clear reset cause, SOC_GLOBAL_RESET pulse, MHICTRL RESET; windowed access (0x310c) for offsets past 0x80000. READY wait 5 s.
- 1133 apollo-mhi-ready-watch: k12l: sw reset ran (link regs set, MHISTATUS 0xff04 = SYS_ERR left over from k12k, cleared by MHICTRL RESET), BHI success, still no READY in 5 s, MHISTATUS 0. The SBL runs and fails later: wait 15 s (cnss mhi,timeout is 10 s), log every MHISTATUS/EE change and, on SYS_ERR, BHI ERRCODE/ERRDBG, Q6 cookie, warm entry, reset cause.
- 1134 apollo-sbl-watch: k12m: 15 s after BHI success (status = 2<<30 | our session id, so a real success) nothing: MHISTATUS 0, EE PBL, no SYS_ERR. (The 0xff04 seen at reset time comes from our own hot/global reset, not from the SBL.) Dump once a second: BHI status/err, Q6 cookie 0x1f80500, scratch 0x4040, warm entry, RC link status, PARF LTSSM, endpoint id and command/status.
- 1135 apollo-clear-vector: k12n: from the first second after BHI success, BHI_STATUS 0xffffffff with ERRCODE 0xef0e0003 (the SBL failing), Q6 cookie 0, link fine (0xb012, endpoint 17cb:1101 cmd 6). The one step of ath11k_pci_sw_reset still missing was ath11k_mhi_clear_vector (TXVECDB 0x360, TXVECSTATUS 0x368, RXVECDB 0x394, RXVECSTATUS 0x39c = 0): stale BHIe doorbells would send the SBL to a vector table that does not exist. Log and clear them (and the same four at the BHIe offset the chip reports); BHI_STATUS = 0 before BHI as mhi_fw_load_bhi does.
- 1136 apollo-sbl-pool: k12o: the vector registers held random values (now zeroed) but the PBL still fails the SBL with ERRCODE 0xef0e0003 right after "success" (EE stays PBL): the bytes it reads may not be ours. The SBL now comes from segment 0 of the GPU-pool block (HLOS RAM below 4 GiB, the same block BHIe uses); boot-arg sweetsblpil=1 keeps the 0x86700000 PIL region.
- 1137 apollo-wlan-msi: k12p: SBL from pool RAM (0xcf8d0000), same result: BHI success, then within a second ERRCODE 0xef0e0003, EE PBL. Memory is not the problem. Linux (ath11k_pci_msi_enable) never runs the chip with MSI off: enable its MSI capability with the address = a word of the pool block (0xf000), data 0, all vectors it supports, INTx disabled, and log that word while waiting for READY.
- 1138 apollo-ipcr-qrtr: Wi-Fi phase 3a (sweetpciestep>=10, default), after mission mode: IPCR channel contexts (20 outbound, 21 inbound, 64 elements, event ring 1, burst off), START_CHAN commands on the command ring (completion code from event ring 0), 16 x 8 KiB receive buffers on 21, a QRTR v1 HELLO from node 1 control port; 8 s of event ring 1 polling, every received QRTR packet logged (control: cmd/service/instance/node/port), remote HELLO answered, buffers re-queued. Pool control area grows to 256 KiB.
- 1139 apollo-wlfw-mem: Wi-Fi phase 3b (sweetpciestep>=11, default): QMI over QRTR DATA from port 1:0x4000 to the WLFW service learned from NEW_SERVER (k12r: 7:1); RESUME_TX when a packet asks confirm_rx; ind_register 0x20 and host_cap 0x34 as ath11k for the QCA6390 (nm_modem 0x1e, BDF + M3 support, mem_cfg_mode 0); request_mem indication 0x35 decoded, each segment from sweet_gpu_pool_alloc (zeroed), respond_mem 0x36 (no segments = "delayed" if the pool cannot serve); wait for fw_mem_ready 0x37. Four rotating 8 KiB TX slots.
- 1140 apollo-wlfw-board: Wi-Fi phase 3c (sweetpciestep>=12, default): cap 0x24 (chip/board/SoC ids, fw version and build id logged), board data 0x25 in 6144-byte segments (file_id = board id, ELF type 1; /chosen/wlanfw,bd_j3s.elf, else bdwlan.elf), m3.bin into the pool + m3_info 0x3c, wait fw_init_done 0x38 and fw_ready 0x21. No regdb (ath11k: QCA6390 supports_regdb false).
- 1141 apollo-qrtr-resume: k12t: cap OK (chip family 0xb, board id 0xff, fw WLAN.HST.1.0.1.r1-01134, built 2022-06-30), bd_j3s.elf segments 0-3 accepted, no answer to the 5th: the firmware had asked confirm_rx on its 5th message and our RESUME_TX put node/port in the server fields, so it stalled at its 10th. RESUME_TX now {cmd 7, node, port}. Boot-arg sweetpciereboot=1: PSCI SYSTEM_RESET 5 s after the test (lands in fastboot).
- 1142 apollo-ce-htc: Wi-Fi phase 4a (sweetpciestep>=13, default) after fw_init_done: wlan_cfg 0x23 (host version WIN, the 9 target CE pipes and 15 service-map entries of ath11k hw.c for the QCA6390, no shadow registers) and wlan_mode 0x22 (mission); force wake (0x3004); a 256 KiB pool block with the pointer page and the CE rings: CE0 and CE3 source rings, CE1/CE2/CE5 buffer + status rings of 32 with 31 x 2 KiB buffers (SRNG registers of hal.c with qca6390_regs, window access); polled receive with buffer recycling; HTC READY parsed, CONNECT_SERVICE for WMI control (1 credit) and HTT (no credit flow), SETUP_COMPLETE_EX, then 5 s of logging whatever arrives.
- 1143 apollo-wmi-init: Wi-Fi phase 4b (sweetpciestep>=14, default): WMI events decoded on the control endpoint; SERVICE_READY (1) gives RF chains and memory requests; WMI_INIT (332 bytes: INIT_CMD, RESOURCE_CONFIG of ath11k_init_wmi_config_qca6390, empty chunk array, single_pdev so no hw-mode TLV) over CE3; wait for WMI READY (2) and log the adapter MAC.
- 1144 apollo-wifi-scan: Wi-Fi phase 4c (sweetpciestep>=15, default) after WMI ready: WMI_VDEV_CREATE for a station vdev 0 with the MAC the firmware reported (two txrx stream configs, 2.4 and 5 GHz), then WMI_START_SCAN with the defaults of ath11k_wmi_start_scan_init (all channels, broadcast probe request, channel statistics). Scan events (4) and every MGMT_RX (0x7001) logged: BSSID, SSID from the first IE, channel and RSSI; a count at the end.
- 1145 apollo-wmi-rescfg-fix: k12w: WMI_INIT sent, then MHI state event 0xff = SYS_ERR, the firmware crashed. The resource config was written one slot late from gtk_offload_max_vdev on, so max_frag_entries got 1024 and num_keep_alive_pattern 22. Offsets corrected (28 gtk, 29 num_msdu_desc, 30 max_frag_entries, ..., 44 flag1, 54 use_pdev_id), flags2 CALC_NEXT_DTIM_COUNT_SET added, and the key fields logged before sending; SYS_ERR now says so in the log.
- 1146 apollo-fw-crashdump: k12x: the config values are right now (vdevs 3, peers 16, tids 32, msdu 1024, frag 10, wow 22, pdev_id 1) and the firmware still crashes ~98 ms after WMI_INIT, so it is not the field values. On SYS_ERR, scan the DDR segments the firmware was given (QMI respond_mem) for printable text and print the runs: Qualcomm firmware leaves its assert message there. Also log EE, MHISTATUS and the BHI error registers.
- 1147 apollo-rddm: k12y: after WMI_INIT the chip goes to EE 3 (RDDM) with MHISTATUS 0xff05 - a controlled firmware assert, with a RAM dump waiting. The DDR segment holds data but no text in its first 256 KiB. Download the dump as Linux mhi_download_rddm_image does (BHIe receive vector at 0x60/0x68/0x70/0x78, 1 MiB area) and print the text runs: the Q6 crash reason is in there.
- 1148 apollo-rddm-size: k12z: RXVECSTATUS stayed 0 with a 1 MiB area. ath11k gives the QCA6390 rddm_size 0x420000, so hand it nine 512 KiB pieces through a nine-entry vector table and scan them all.
- 1149 apollo-rddm-assert: k13a: the dump arrives (4.5 MiB, 3.2 s) and holds "Asserted in:0x1503340:0x1530258, line#502" plus the J3S board data symbol, so the firmware does load our calibration and then asserts. Both addresses fall in code segments of amss20.bin, not strings, so print 192 bytes around every "Assert" in all nine pieces and every text run of 28 characters or more. Also set up the CE4 (host->target HTT) and CE7 source rings, which ath11k_ce_init_pipes creates and we did not.
- 1150 apollo-wmi-minimal: k13b: the assert record sits next to "cmnos_thread.c", so the firmware asserts at line 502 of its thread layer. ath11k order confirmed (core.c): wlan_cfg/wlan_mode, ce_init_pipes, dp_alloc, then htc, service ready, dp_pdev_reo_setup, wmi_cmd_init - so the whole HAL/DP ring setup precedes INIT and we have none of it. Boot-arg sweetwmimin=1 asks for one vdev and four peers: if that asserts too, the config is not the missing piece and the DP rings are.
- mkadt: apollo virtual-timer-intid 27 (kona DT timer PPIs 13/14/11/12; redfin's 19 left the timer silent: every sleep, the 30 s IORTC wait and the WDT pet thread hung, then the watchdog reset the phone)

## 2 dicembre 2026 — il giro da tre minuti

Il collo di bottiglia del lavoro sul Wi-Fi non e' la difficolta': sono i tre
minuti per prova e le dieci prove a notte. Misurato: build ~70 s, run ~200 s,
di cui attese fisse `ping -n 120`, `ping -n 30`, `ping -n 12`. Il kernel fa il
lavoro Wi-Fi tra i 70 e i 92 secondi di vita sua; tutto il resto e' aspettare.

Fatto:

- **build in parallelo al telefono** (`tools/go/zb-build.bat`): la
  compilazione non tocca il telefono, quindi parte staccata e il guardiano
  torna al suo giro. 70 s.
- **sondare invece di contare** (`tools/go/bf-run.bat`): `fastboot devices` e
  `adb devices` sondati, non attesi a tempo. Recupera secondi subito ed e'
  cio' che rende utile abbassare `flamereboot`.
- **la coda del lavoro Wi-Fi** (patch 1310): i venti secondi finali solo
  quando leggiamo il log del firmware, che lo spedisce solo quando il suo
  anello si riempie. Senza quello, due secondi. Il lavoro chiude a ~72 s e
  `flamereboot` puo' scendere a 85.

Da fare, nell'ordine:

- **la firma delle commit** (deciso il 2 dicembre, da fare per prima cosa):
  oggi l'autore di ogni commit e' `Claude <noreply@anthropic.com>`, e la
  pagina dei contributors del repo dice `claude 465` contro `peppedess 2`.
  Il lavoro e' di Giuseppe: le decisioni, l'hardware, le notti. Va messo
  `user.name`/`user.email` nella configurazione locale dei due alberi
  (`ios-apollo` e la copia di `xnu`) perche' l'autore sia lui, tenendo
  `Co-Authored-By: Claude ...` come coautore, che e' la convenzione e c'e'
  gia' in fondo a ogni messaggio. La storia passata si lascia com'e':
  riscrivere 928 commit non vale il disturbo.
- **la build veloce**: il make vero dura 8 secondi, gli altri sessanta sono
  clone del repo e 462 patch applicate ogni volta per cambiare un file.
  `apollo-wsl.sh` sincronizza gia' solo i file cambiati nell'albero di
  lavoro: serve un modo che salti clone e patch quando il diff e' solo in
  `bsd/dev/apollo_pcie.c`. Da 70 a ~15 secondi.
- **piu' esperimenti per avvio**: dove le ipotesi sono enumerabili (come le
  otto combinazioni del descrittore TCL) il kernel puo' scorrerle in un boot
  solo, una per ritrasmissione dell'access point. Non riduce il giro, riduce
  il numero di giri.
- **i settanta secondi prima che il Wi-Fi parta**: il thread parte tardi nel
  boot, dopo SpringBoard. Se la radio non dipende da iOS avviato sono
  cinquanta secondi, ma va capito prima perche' parte li'.
- **la console su USB** (`sweetusb=0` nei boot-args): se si potesse leggere
  la console in diretta sul cavo cadrebbero insieme il `dd` da recovery, il
  passaggio in recovery e la latenza tra «il kernel ha fatto» e «io leggo».
  `apollo-k1.sh` dice perche' e' spento: «Drivers that still carry Pixel 5
  (lito) addresses stay off: USB, touch, GPU/Metal, cpufreq». Non e' rotto in
  modo misterioso, e' solo mai stato portato su kona — e GPU, Metal e touch,
  che erano nella stessa lista, oggi sono accesi.
- **l'impacchettamento in WSL**: oggi il giro ha tre passi sul PC con il
  container in mezzo (compila, impacchetta qui, avvia). `apollo-k1.sh` gira
  in WSL come la build; gli servono i blob del firmware del telefono, che per
  scelta non stanno in git ma si ricavano dalla ROM sulla Scrivania. Messi
  una volta, il giro diventa un innesco solo.
- **`tools-localbuild` non e' fissato**: `apollo-wsl.sh` clona a ogni build
  `DenialOfGravity/ios-redfin` ramo `tools-localbuild` per gli script di
  localbuild, riscrivendo solo `REPO_URL`. La build dipende quindi da un ramo
  di qualcun altro nel momento in cui gira: se si muove, si muove sotto di
  noi. Va fissato a un commit, o copiato nel repo.
