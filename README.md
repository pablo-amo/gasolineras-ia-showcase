# Fuel Station AI · fuel purchasing and sales with Claude

**A mobile-first web app (PWA) that a fuel station uses every day to control fuel purchases, sales, stock and margin, with AI doing the tedious data entry.** In use at a fuel station in Cuenca (Spain).

> The real app is private (it is a product with customer data). This repository is a clean showcase with selected, anonymised code.

---

## The problem

A small fuel station buys a ~33,000-litre truck every few days. Every morning it receives prices from **5 suppliers**, each in its own format (a table in the email body, an attached PDF, a photo…), with or without excise duty, with early-payment discounts and an order cut-off time. Comparing them by hand is slow and error-prone.

On top of that, at the end of each day staff must record litres sold, price changes and deliveries received, and from that work out **stock**, **revenue** and **real margin**. This is usually done on paper and in spreadsheets.

## What the app does

- **Today's prices:** collects the 5 suppliers' prices in one table, highlights the cheapest for each product and proposes the order (what fits in the tanks), respecting rules such as "this supplier must be bought from as a single order".
- **Daily closing:** forecourt staff enter the litres sold and the card-terminal total; the app warns if it doesn't add up or if a number looks wrong.
- **Stock and alerts:** stock per product = opening + purchased − sold, corrected with real tank readings. Push alert when stock falls below the minimum, or when at the current sales rate it will reach it in a few days.
- **Owner dashboard:** margin, litres and revenue by day, week, month, quarter and year, with charts and comparison with the previous period.
- **Competition:** daily prices of nearby stations (Spanish Ministry open data) and our position.
- **Roles:** forecourt (daily closing and price changes only), manager and owner. Login with name + PIN on the shop's shared phone.
- **Multiple stations in one app:** each client is a configuration row; database security (Row Level Security) ensures each one only sees its own data.

## Architecture

```mermaid
flowchart LR
    subgraph Mobile["📱 PWA (React + Vite)"]
        UI[Screens by role<br/>forecourt · manager · owner]
    end

    subgraph Supabase["Supabase"]
        DB[(PostgreSQL<br/>RLS per station)]
        EF[Edge Functions<br/>Deno]
        RT[Realtime]
    end

    subgraph Server["Self-hosted server"]
        N8N[n8n]
    end

    MAIL[📧 Emails from<br/>5 suppliers] --> N8N
    MIN[🏛️ Ministry API<br/>competitor prices] --> N8N
    N8N -- "text, HTML, PDF" --> CLAUDE[🤖 Claude API<br/>structured JSON output]
    CLAUDE --> N8N
    N8N -- "validated prices" --> DB
    N8N --> TG[💬 Telegram]
    N8N -- "calls" --> EF

    UI -- "authenticated queries" --> DB
    UI -- "photo of shift sheet or delivery note" --> EF
    EF -- "image" --> CLAUDE
    EF --> PUSH[🔔 Push alerts]
    DB --> RT --> UI
```

## How AI is used

AI is used to **remove typing work, not to make decisions**. A person or a code validation always checks before anything is saved.

1. **Supplier price emails (in production).** n8n receives each email, converts the HTML to text (some suppliers only put the table in the HTML version), attaches any PDFs or images and asks Claude for a **JSON with a fixed schema**: supplier, date, validity, order cut-off time, price per product in €/1,000 L, whether excise duty is included, and early-payment discount. A code node then **validates** the result (known supplier, valid date, price within a reasonable range, adds excise duty if missing) and only then saves it. If anything fails, it sends a Telegram alert with the reason. → [`ejemplos/n8n/leer-precios-correo.json`](ejemplos/n8n/leer-precios-correo.json)
2. **Photos of hand-written shift sheets and delivery notes (prototype).** An Edge Function sends the photo to Claude with a **strict JSON Schema** (`output_config.format`) built from that station's products and suppliers. The app pre-fills the form with what was read; the user reviews and taps "Yes, save". Reading doubts (crossed-out or illegible items) come back in a `dudas` (doubts) field. → [`ejemplos/supabase/functions/leer-foto/index.ts`](ejemplos/supabase/functions/leer-foto/index.ts)

Design decisions:
- Small, cheap model for the emails (they are repetitive) and a larger model for hand-written photos.
- Product and supplier lists come from each client's database, not hard-coded in the prompt.
- The model never writes to the database: it returns data, code validates it and a person confirms.

## Figures (honest)

- **5 suppliers** compared automatically every day.
- The typical gap between the cheapest and the most expensive supplier is **5.5–8 cents per litre**: on a 33,000 L truck that is **about €1,800–2,600 per order**.
- **In use** at a fuel station in Cuenca, Spain.
- **Photo reading** is a **prototype** tested with real shift sheets and delivery notes; not yet in production.

## Stack

| Layer | Technology |
|---|---|
| App | React + Vite, installable PWA, Web Push |
| Data | Supabase: PostgreSQL, multi-tenant Row Level Security, SQL functions, Realtime |
| Backend | Supabase Edge Functions (Deno, TypeScript) |
| Automation | Self-hosted n8n (Docker) with daily backups |
| AI | Claude API (Anthropic): structured JSON output, PDF and image reading |
| Alerts | Telegram and push notifications |
| Deployment | GitHub + Netlify (staging and production branches) |

## What's in this repository

```
ejemplos/
├── supabase/
│   ├── esquema.sql                    # tables, RLS per station and weighted-average-cost margin calculation
│   └── functions/leer-foto/index.ts   # Edge Function: photo → Claude → validated JSON
└── n8n/
    └── leer-precios-correo.json       # workflow: email → Claude → validation → Supabase + Telegram
```

These are **adapted and anonymised** pieces of the real app: no keys, no server addresses and invented names ("Distribuidor A..E", "Gasolinera Demo"). It is not the complete app and is not meant to run as-is. Code comments are in Spanish.

## How it was built

The app was developed with **Claude Code**. My role was product and business owner: defining requirements from the station's real day-to-day operations, setting the business rules (comparison basis excluding VAT and including excise duty, weighted average cost, freight and early-payment terms, per-supplier purchasing rules), deciding the architecture (Supabase with multi-tenant RLS, self-hosted n8n, human validation of everything the AI reads), and testing each part with real data before putting it into use.

---

### Resumen en español

App web (PWA) que una gasolinera de Cuenca usa a diario para controlar compras, ventas, stock y margen del combustible. Claude lee los correos de precios de 5 distribuidores y las fotos de los partes manuscritos y devuelve JSON estructurado; el código valida y una persona confirma antes de guardar nada. La diferencia típica entre distribuidores es de 5,5 a 8 céntimos por litro: unos 1.800–2.600 € por camión de 33.000 L. La app real es privada; este repositorio es un escaparate con código seleccionado y anonimizado.

© Pablo Amo Ruiz-Capillas. Code published as a showcase only; no licence to use is granted.
