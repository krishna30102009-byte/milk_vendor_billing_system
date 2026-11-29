# MilkBill — Implementation Plan

Comprehensive implementation roadmap for **MilkBill** (Milk Vendor Billing System) based on Feature Requirements v1.3, the 15-screen UI design specification, and bilingual (English / Hindi) localization.

---

## Architecture Overview

- **Platform Target:** Android-first installable Progressive Web App (PWA) with full-screen mobile shell.
- **Frontend Core:** React 18+, Vite, TypeScript, Tailwind CSS, Lucide Icons, shadcn/ui.
- **Localization (i18n):** Bilingual English & Hindi (हिन्दी) support with 1-tap header toggle, persistent language state (localStorage), and localized bill/statement exports.
- **Backend & Persistence:** Lovable Cloud (PostgreSQL / Supabase Auth & Database), Row Level Security (RLS) for strict vendor tenant isolation.
- **Local Cache & Offline:** LocalStorage / IndexedDB entry queue with automatic sync indicators (, , ).
- **Document Engine:** Client-side vector/canvas PDF generator for offline-ready bill & statement generation, with direct WhatsApp / native share integration in English or Hindi.

---

## Phased Roadmap

### Phase 1: Foundation, Auth & Mobile Navigation Shell
**Goal:** Establish vendor tenant security, Android-native app chrome, and bilingual support foundation.
- **Screens Covered:** Screen 1 (Login), Screen 2 (Create Account), Main Shell.
- **Deliverables:**
  - Vendor authentication (Email/Password login, session persistence, secure logout).
  - Multi-tenant data segregation: Each vendor accesses only their own customers and bills.
  - **Bilingual i18n Engine:** Lightweight React context supporting English and Hindi (हिन्दी); 1-tap  toggle in top navigation header.
  - Mobile bottom navigation bar:
    - **Home** () / **होम**
    - **Customers** () / **ग्राहक**
    - **Entry** () / **दैनिक एंट्री**
    - **Bills** () / **बिल**
    - **More** () / **सेटिंग्स**
  - Top app bar with sync status indicator ( /  / ), language toggle chip, and dairy identity.

---

### Phase 2: Customer Registry & Milk Rate Engine
**Goal:** Manage customer directory with strict separation of cow and buffalo milk, plus historical pricing.
- **Screens Covered:** Screen 4 & 5 (Customer List), Screen 6 (Add Customer), Screen 10 (Milk Rates).
- **Deliverables:**
  - **Customer Registry:**
    - Separate Cow (गाय) and Buffalo (भैंस) customer segmentation tabs.
    - Fields: Full name, phone, address/delivery notes, milk type (Cow/Buffalo), default daily quantity (L), active/inactive status.
    - Quick search and filtering by name, route, or pending balance status.
  - **Dated Milk Rate Engine:**
    - Initial baseline rates: Buffalo (₹70/L), Cow (₹56/L).
    - Rate schedule table with  dates.
    - Rule: Rate updates apply only to future entries; historical entries and past bills are immutable.

---

### Phase 3: Daily Attendance & Milk Entry Engine
**Goal:** High-speed daily morning/evening milk logging built for mobile field operation.
- **Screens Covered:** Screen 8 (Daily Entry List), Screen 9 (Quick Quantity Entry Sheet).
- **Deliverables:**
  - Shift switcher: Morning (सुबह) and Evening (शाम).
  - Date navigator with quick "Today" (आज), "Yesterday" (कल), and custom date picker.
  - Summary progress counters:  (दर्ज),  (बंद), and  (बाकी) count chips.
  - **Critical Business Rule:** Missing is not zero.
    - Unrecorded days remain distinctly pending.
    - Explicit zero (e.g., customer paused milk) records as 0 L at ₹0 ().
  - **Quick Quantity Sheet:**
    - One-tap preset chips: , , , , , .
    - Custom quantity decimal input.
    - Instant live price preview based on the applicable rate for that date.
  - **"Mark Milk Closed" Action:**
    - Batch-mark an entire date (or morning/evening delivery) as closed for all customers or by milk type with an optional reason.

---

### Phase 4: Customer Profile & Payment Ledger
**Goal:** Complete transparency for customer milk intake and payment tracking.
- **Screens Covered:** Screen 7 (Customer Profile), Screen 11 (Record Payment).
- **Deliverables:**
  - **Customer Detail Hub:**
    - Profile header with contact info, milk type badge, default quantity, and current outstanding dues.
    - 3-tab ledger:
      1. **Milk History (दूध का विवरण):** Chronological daily log showing date, shift, quantity, daily cost, and delivery status.
      2. **Payments (भुगतान इतिहास):** Historical record of payments with date, amount, mode, and receipt notes.
      3. **Bills (मासिक बिल):** Archive of past monthly bills.
  - **Payment Collection Module:**
    - Record payment: Amount, payment date, payment mode (, , ), transaction reference/note.
    - Real-time balance recalculation and receipt confirmation.

---

### Phase 5: Automated Monthly Billing & Rollover
**Goal:** End-of-month calculation, balance carry-forward, and billing lifecycle.
- **Screens Covered:** Screen 12 (Monthly Bills List), Screen 13 (Bill Preview).
- **Deliverables:**
  - Monthly billing cycle engine:
    - Sum of dated deliveries × applicable dated rates.
    - Automatic inclusion of Previous Carried-Forward Balance ().
    - Deduction of payments logged during the billing cycle ().
    - Final .
  - Batch "Generate All Bills" action.
  - Bill states: , , , , .
  - Seamless month rollover: Unpaid dues carry over to the subsequent month without modifying finalized bills.

---

### Phase 6: Document Engine (PDFs & WhatsApp Sharing)
**Goal:** Professional printable and shareable statements for customers in English and Hindi.
- **Screens Covered:** Screen 13 (Monthly Bill PDF), Screen 14 (Milk Statement PDF).
- **Deliverables:**
  - **Monthly Bill PDF:** Clean dairy invoice featuring dairy shop name, customer info, delivery date range, total liters, rate breakdown, previous dues, payments received, and final balance.
  - **Date-Wise Milk Statement PDF:** Detailed day-by-day itemized delivery sheet for dispute resolution.
  - **Bilingual WhatsApp Text Templates:**
    - Hindi formatted message template with greeting, period, liters, rate, and amount payable.
    - English formatted message template.
  - Client-side rendering (works offline without external cloud storage costs).
  - One-tap Print and Native Share / WhatsApp Web integration.

---

### Phase 7: Dashboard, Reminders & Settings
**Goal:** Vendor day-to-day command center and alert system.
- **Screens Covered:** Screen 3 (Dashboard / Home), Screen 15 (More / Settings).
- **Deliverables:**
  - Home dashboard metrics:
    - Today's completion rate (e.g. ).
    - Cow customer count, Buffalo customer count.
    - Total outstanding market dues (₹).
    - Quick access shortcut cards (Cow, Buffalo, Attendance, Payments, Bills, Reports).
  - Daily 11:00 PM reminder banner to log pending entries.
  - Settings panel: Shop/dairy profile, language selection ( / ), reminder toggles, rate configuration, sync status, and account logout.

---

### Phase 8: Offline Resilience, PWA Optimization & Testing
**Goal:** Ensure zero data loss in poor connectivity areas and app store readiness.
- **Deliverables:**
  - Offline-first mutation queue (entries saved locally immediately, synced to Lovable Cloud when online).
  - Installable PWA manifest with mobile app icon, splash screen, and standalone display mode.
  - Unit & end-to-end testing of core financial formulas:
    - Missing vs zero milk days.
    - Mid-month rate changes.
    - Partial payment allocations and carry-forward balances.
    - Language switching state retention across app restarts.
