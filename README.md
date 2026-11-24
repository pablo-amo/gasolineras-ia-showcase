# Gasolineras IA · compra y venta de combustible con Claude

> **English summary.** A mobile-first web app (PWA) that a fuel station uses every day to control fuel purchases, sales, stock and margin. AI does the boring data entry: Claude reads the daily price emails (HTML and PDF) from 5 fuel suppliers and returns structured JSON, and it reads photos of hand-written shift sheets and delivery notes. A human always reviews before anything is saved. Stack: React + Vite, Supabase (PostgreSQL with multi-tenant Row Level Security, Edge Functions in Deno), n8n on a self-hosted server, Claude API, Web Push and Telegram. In use at a fuel station in Cuenca (Spain). The real app is private (it is a product with customer data); this repository is a clean showcase with selected, anonymised code.

---

## El problema

Una gasolinera pequeña compra un camión de unos 33.000 litros cada pocos días. Cada mañana le llegan los precios de **5 distribuidores**, cada uno con su formato (tabla en el correo, PDF adjunto, foto...), con o sin impuesto especial, con descuentos por pronto pago y con hora límite para pedir. Comparar a mano lleva tiempo y es fácil equivocarse.

Además, al cerrar cada día hay que apuntar litros vendidos, cambios de precio y camiones recibidos, y con eso saber el **stock**, lo **facturado** y el **margen real**. Normalmente se hace en papel y en hojas de cálculo.

## Qué hace la app

- **Precios de hoy:** junta los precios de los 5 distribuidores en una tabla, marca el más barato de cada producto y propone el pedido (lo que cabe en los tanques), respetando reglas como "a este distribuidor hay que comprarle todo junto".
- **Cerrar el día:** el personal de pista apunta los litros vendidos y el importe del datáfono; la app avisa si no cuadra o si un número parece raro.
- **Stock y avisos:** stock de cada producto = inicial + comprado − vendido, corregido con mediciones reales. Aviso en el móvil cuando baja del mínimo o cuando, al ritmo de venta, faltan pocos días para llegar a él.
- **Resumen para el dueño:** margen, litros y facturado por día, semana, mes, trimestre y año, con gráficas y comparación con el periodo anterior.
- **Competencia:** precios diarios de las gasolineras cercanas (datos abiertos del Ministerio) y nuestra posición.
- **Perfiles:** pista (solo cerrar el día y cambiar precio), encargado y jefe. Entrada con nombre + PIN en el móvil compartido de la tienda.
- **Varias gasolineras en la misma app:** cada cliente es una fila de configuración; la seguridad de la base de datos (RLS) hace que cada uno vea solo lo suyo.

<!-- CAPTURAS: pon aquí 3-4 capturas del móvil (Precios de hoy, Cerrar el día, Resumen) -->
> 📸 _Hueco para capturas de pantalla._

<!-- VÍDEO: enlace a un vídeo corto (1-2 min) enseñando la app -->
> 🎬 _Hueco para un vídeo de demostración._

## Arquitectura

```mermaid
flowchart LR
    subgraph Movil["📱 PWA (React + Vite)"]
        UI[Pantallas por perfil<br/>pista · encargado · jefe]
    end

    subgraph Supabase["Supabase"]
        DB[(PostgreSQL<br/>RLS por gasolinera)]
        EF[Edge Functions<br/>Deno]
        RT[Realtime]
    end

    subgraph Servidor["Servidor propio"]
        N8N[n8n]
    end

    CORREO[📧 Correos de<br/>5 distribuidores] --> N8N
    MIN[🏛️ API del Ministerio<br/>precios de competencia] --> N8N
    N8N -- "texto, HTML, PDF" --> CLAUDE[🤖 Claude API<br/>salida JSON estructurada]
    CLAUDE --> N8N
    N8N -- "precios validados" --> DB
    N8N --> TG[💬 Telegram]
    N8N -- "llama" --> EF

    UI -- "consultas con sesión" --> DB
    UI -- "foto del parte o albarán" --> EF
    EF -- "imagen" --> CLAUDE
    EF --> PUSH[🔔 Avisos push]
    DB --> RT --> UI
```

## Cómo se usa la IA

La IA se usa para **quitar trabajo de teclear**, no para decidir. Siempre hay una persona o una validación por código antes de guardar.

1. **Correos de precios (en producción).** n8n recibe cada correo, convierte el HTML a texto (algunos distribuidores solo ponen la tabla en la versión HTML), añade los PDF o imágenes adjuntos y pide a Claude un **JSON con un formato fijo**: distribuidor, fecha, vigencia, hora límite de pedido, precio de cada producto en €/1.000 L, si incluye impuesto especial y descuento por pronto pago. Después un nodo de código **comprueba** el resultado (distribuidor conocido, fecha válida, precio en un rango razonable, suma el impuesto si no venía) y solo entonces lo guarda. Si algo falla, avisa por Telegram con el motivo. → [`ejemplos/n8n/leer-precios-correo.json`](ejemplos/n8n/leer-precios-correo.json)
2. **Fotos de partes de turno y albaranes (prototipo).** Una Edge Function manda la foto a Claude con un **JSON Schema estricto** (`output_config.format`), construido con los productos y distribuidores de esa gasolinera. La app rellena el formulario con lo leído y la persona revisa y pulsa "Sí, guardar". Las dudas de lectura (algo tachado, ilegible) vuelven en un campo `dudas`. → [`ejemplos/supabase/functions/leer-foto/index.ts`](ejemplos/supabase/functions/leer-foto/index.ts)

Decisiones de diseño:
- Modelo pequeño y barato para los correos (son repetitivos) y modelo grande para fotos manuscritas.
- Las listas de productos y distribuidores salen de la base de datos de cada cliente, no van fijas en el prompt.
- El modelo nunca escribe en la base de datos: devuelve datos, el código valida y la persona confirma.

## Cifras (honestas)

- **5 distribuidores** comparados cada día de forma automática.
- La diferencia típica entre el más barato y el más caro es de **5,5 a 8 céntimos por litro**: en una cisterna de 33.000 L son **unos 1.800-2.600 €** de diferencia por pedido.
- **En uso** en una estación de servicio en Cuenca.
- La **lectura de fotos** es un **prototipo** probado con partes y albaranes reales; todavía no está en producción.

## Stack

| Capa | Tecnología |
|---|---|
| App | React + Vite, PWA instalable, Web Push |
| Datos | Supabase: PostgreSQL, Row Level Security multi-cliente, funciones SQL, Realtime |
| Backend | Supabase Edge Functions (Deno, TypeScript) |
| Automatización | n8n autoalojado (Docker) en un servidor propio, copias de seguridad diarias |
| IA | Claude API (Anthropic): salida estructurada JSON, lectura de PDF e imágenes |
| Avisos | Telegram y notificaciones push |
| Publicación | GitHub + Netlify (rama de pruebas y producción) |

## Qué hay en este repositorio

```
ejemplos/
├── supabase/
│   ├── esquema.sql                    # tablas, RLS por gasolinera y cálculo de margen por coste medio ponderado
│   └── functions/leer-foto/index.ts   # Edge Function: foto → Claude → JSON validado
└── n8n/
    └── leer-precios-correo.json       # flujo: correo → Claude → validación → Supabase + Telegram
```

Son piezas **adaptadas y anonimizadas** de la app real: sin claves, sin direcciones de servidores y con nombres inventados ("Distribuidor A..E", "Gasolinera Demo"). No es la app completa ni está pensado para ejecutarse tal cual.

## Cómo se hizo

La app está desarrollada con **Claude Code**. Mi papel ha sido el de responsable de producto y del negocio: definir los requisitos con el día a día real de la gasolinera, fijar las reglas de negocio (base de comparación sin IVA y con impuesto especial, coste medio ponderado, portes y pronto pago, reglas de compra por distribuidor), decidir la arquitectura (Supabase con RLS multi-cliente, n8n en servidor propio, validación humana de todo lo que lee la IA), y probar cada parte con datos reales antes de ponerla en uso.

---

© Pablo Amo. Código publicado solo como muestra; no se concede licencia de uso.
