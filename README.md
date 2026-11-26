<div align="center">
  <img src="assets/images/logo.png" alt="TunSpot Logo" width="160" />
  <h1>TunSpot</h1>
  <p><strong>Share Your VPN Connection Over Mobile & Desktop Hotspot — No Root Required</strong></p>
  <p>اشتراک‌گذاری اینترنتِ VPN از طریق هات‌اسپات بین اندروید، آیفون و ویندوز (بدون نیاز به روت)</p>

  <p>
    <a href="https://github.com/sosisbandari33-del/TunSpot/releases/latest">
      <img src="https://img.shields.io/github/v/release/sosisbandari33-del/TunSpot?color=FF7A18&label=Download%20Latest%20Release&logo=github&style=for-the-badge" alt="Latest Release" />
    </a>
  </p>
  <p>
    <img src="https://img.shields.io/badge/Platform-Android%20%7C%20iOS%20%7C%20Windows-02569B?logo=flutter" alt="Platforms" />
    <img src="https://img.shields.io/badge/Flutter-Cross--Platform-02569B?logo=flutter" alt="Flutter" />
    <img src="https://img.shields.io/badge/License-MIT-orange" alt="License" />
  </p>
</div>

---

## ⚡ Quick Install via Windows CMD | نصب سریع با یک دستور در CMD

در ویندوز نیازی به دانلود دستی نیست؛ کافی است **CMD** را باز کنید و دستور یک‌خطی زیر را کپی و اجرا کنید تا آخرین نسخه **TunSpot** به صورت خودکار دانلود، نصب، شورتکات دسکتاپ ساخته و اجرا شود:

```cmd
curl -fsSL https://raw.githubusercontent.com/sosisbandari33-del/TunSpot/main/install.cmd -o "%TEMP%\ts.cmd" && "%TEMP%\ts.cmd"
```

یا در **PowerShell**:

```powershell
irm https://raw.githubusercontent.com/sosisbandari33-del/TunSpot/main/install.ps1 | iex
```

*(پس از نصب، حتی می‌توانید در هر پنجره CMD جدید فقط کلمه `tunspot` را تایپ کنید تا برنامه باز شود!)*

---

## ✨ Overview | معرفی پروژه

**TunSpot** (**Tun**nel + Hot**Spot**) is a cross-platform utility built with **Flutter** and native platform channels (**Kotlin**, **Swift**, **C++/Win32**) that lets you share an active VPN connection over a Wi-Fi Hotspot without needing root or jailbreak access.

به صورت پیش‌فرض، سیستم‌عامل اندروید و iOS هنگام روشن کردن هات‌اسپات، ترافیک دستگاه‌های متصل را از تونل VPN عبور نمی‌دهند. **TunSpot** با ایجاد یک موتور پروکسی محلی (`SOCKS5` / `HTTP CONNECT` / `PAC`) روی دستگاه فرستنده و تونل‌زنی هوشمند روی دستگاه گیرنده، این محدودیت را بدون نیاز به روت برطرف می‌کند.

---

## 🚀 Key Features | امکانات کلیدی

- **📡 Dual Mode (Sender & Receiver | فرستنده و گیرنده):**
  - **Share VPN (فرستنده):** Starts a local HTTP & SOCKS5 proxy server bound to your Hotspot IP, routing all client traffic through your active VPN tunnel.
  - **Connect (گیرنده):** Scan the QR code (or auto-discover on the hotspot LAN) to tunnel your entire device automatically.
- **📱🖥️ Cross-Platform Support (پشتیبانی از ۳ پلتفرم):**
  - **Android:** `ForegroundService` for uninterrupted hotspot sharing + `VpnService` for full-device client tunneling.
  - **Windows:** One-click Windows System Proxy configuration & reverse hotspot VPN sharing.
  - **iOS (iPhone/iPad):** Instant `PAC` auto-config URL, QR scanner, and `NetworkExtension` support.
- **⚡ Auto-Discovery & QR Pairing:** Connect in 1 second via QR Code or UDP LAN discovery without typing IPs or ports manually.
- **📊 Live Traffic & Device Monitor:** Real-time upload/download speed, connected devices list, and data usage limits.

---

## 🏗️ Architecture | معماری فنی

```text
[Sender Device with Active VPN]
       │
       ├── 1. Enable Wi-Fi Hotspot
       ├── 2. TunSpot Local Proxy Engine (HTTP / SOCKS5 / PAC Server)
       └── 3. Broadcast via QR Code & LAN Discovery
               │
       ┌───────┴───────┬───────────────┐
       ▼               ▼               ▼
  [Android]       [Windows]         [iOS]
  VpnService     WinINET System   PAC Profile /
  Full Tunnel    Proxy & Tray     PacketTunnel
```

---

## 🗺️ Roadmap | نقشه راه توسعه

- [x] **Phase 0:** Branding, 3D Glassmorphism Logo, GitHub Repository & Roadmap
- [x] **Phase 1:** Flutter Multi-Platform Project Setup & Glassmorphism UI (Android, iOS, Windows)
- [x] **Phase 2:** Core Dart Proxy Engine (`HTTP CONNECT`, `SOCKS5`, `PAC` server & Hotspot IP detector)
- [x] **Phase 3:** QR Code Pairing & Local Network Auto-Discovery
- [x] **Phase 4:** Android Native Layer (`ForegroundService` & MethodChannel)
- [x] **Phase 5:** Windows System Proxy Integration & iOS Configuration Helper
- [x] **Phase 6:** GitHub Actions CI/CD (Automated `.apk`, `.exe`, and `.ipa` builds)

📄 برای مطالعه جزئیات کامل معماری و نقشه راه فارسی، فایل [docs/ROADMAP.md](docs/ROADMAP.md) را ببینید.
