// Edge Function (Supabase, Deno): lee con Claude la foto de la hoja de cierre de
// turno o del albarán de un camión y devuelve los números para rellenar el
// formulario. NO guarda nada: la persona revisa lo leído y pulsa "Sí, guardar".
//
// Secretos necesarios (Supabase → Edge Functions → Secrets):
//   ANTHROPIC_API_KEY, SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY
import Anthropic from 'npm:@anthropic-ai/sdk';
import { createClient } from 'npm:@supabase/supabase-js@2';

const claude = new Anthropic({ apiKey: Deno.env.get('ANTHROPIC_API_KEY') });
const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const responder = (cuerpo: unknown, estado = 200) =>
  new Response(JSON.stringify(cuerpo), { status: estado, headers: { ...cors, 'Content-Type': 'application/json' } });

// Usuario de la app que hace la petición (con su sesión), o null
async function usuarioDe(req: Request) {
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (!jwt) return null;
  const { data } = await admin.auth.getUser(jwt);
  return data?.user ?? null;
}

// ---------------------------------------------------------------------------
// Esquemas JSON estrictos: Claude solo puede devolver exactamente esta forma.
// Los productos y distribuidores salen de la base de datos de cada gasolinera.
// ---------------------------------------------------------------------------
const numero = { type: 'number' };
const texto = { type: 'string' };
const objeto = (properties: Record<string, unknown>) => ({
  type: 'object',
  properties,
  required: Object.keys(properties),
  additionalProperties: false,
});

function esquemaTurno(productos: string[]) {
  return objeto({
    fecha: { ...texto, description: 'Fecha del turno en formato AAAA-MM-DD, o "" si no se lee' },
    productos: {
      type: 'array',
      items: objeto({
        producto: { type: 'string', enum: productos },
        contador_inicial: numero,
        contador_final: numero,
        litros: { ...numero, description: 'Columna TOTAL L. (si hay una cuenta escrita, el resultado final)' },
        precio: { ...numero, description: 'Precio por litro, p. ej. 1.845' },
        total: { ...numero, description: 'Columna TOTAL en euros' },
      }),
    },
    dudas: { ...texto, description: 'Qué no se lee bien o está tachado, en español sencillo; "" si todo está claro' },
  });
}

function esquemaAlbaran(productos: string[], distribuidores: string[]) {
  return objeto({
    fecha: { ...texto, description: 'Fecha de carga/despacho en formato AAAA-MM-DD, o "" si no se lee' },
    distribuidor: { type: 'string', enum: [...distribuidores, 'No lo sé'] },
    numero: { ...texto, description: 'Número de albarán, o ""' },
    lineas: {
      type: 'array',
      items: objeto({ producto: { type: 'string', enum: productos }, litros: numero }),
    },
    dudas: { ...texto, description: 'Qué no se lee bien, en español sencillo; "" si todo está claro' },
  });
}

const INSTRUCCIONES = {
  turno: (productos: string[]) =>
    `Es la foto de la hoja de cierre de turno de una gasolinera, escrita a mano. Lee la fecha y, de cada producto (${productos.join(', ')}), la numeración inicial y final del contador, el TOTAL L. (litros vendidos), el PRECIO/L. y el TOTAL en euros. "SIN PLOMO 95" es Gasolina 95 y "GASOLEO A" es Gasóleo A. Si en TOTAL L. hay una cuenta (por ejemplo "1051-400=651"), pon el resultado final. Si un número no se lee, pon 0 y explícalo en dudas. Los números van con coma decimal en la hoja: devuélvelos como números. No inventes nada.`,
  albaran: (productos: string[], distribuidores: string[]) =>
    `Es la foto del albarán (documento de transporte) de un camión de combustible que ha descargado en una gasolinera. Lee la fecha de despacho, el distribuidor (uno de: ${distribuidores.join(', ')}; el operador logístico no es el distribuidor: búscalo en el logo, en la web de las condiciones o en el suministrador; si no lo sabes, "No lo sé"), el número de albarán y los litros de cada línea. Cada línea es un compartimento: pon una línea por compartimento. Los gasóleos de automoción son "Gasóleo A" y las gasolinas 95 o 98 son "Gasolina 95" (productos posibles: ${productos.join(', ')}). Si un número no se lee, pon 0 y explícalo en dudas. No inventes nada.`,
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return responder({ error: 'Método no permitido' }, 405);

  try {
    const quien = await usuarioDe(req);
    if (!quien) return responder({ error: 'Tienes que entrar en la app' }, 401);
    const { gasolinera_id, tipo, imagen } = await req.json();
    if (typeof gasolinera_id !== 'string' || !['turno', 'albaran'].includes(tipo) || typeof imagen !== 'string') {
      return responder({ error: 'Faltan datos' }, 400);
    }

    // Solo personas de esa gasolinera (cualquier perfil)
    const { data: socio } = await admin.from('usuarios_gasolinera').select('user_id')
      .eq('gasolinera_id', gasolinera_id).eq('user_id', quien.id).maybeSingle();
    if (!socio) return responder({ error: 'No eres de esta gasolinera' }, 403);

    const [prods, dists] = await Promise.all([
      admin.from('productos').select('id, nombre').eq('gasolinera_id', gasolinera_id).eq('activo', true).order('orden'),
      admin.from('distribuidores').select('id, nombre').eq('gasolinera_id', gasolinera_id).eq('activo', true).order('nombre'),
    ]);
    if (prods.error) throw prods.error;
    if (dists.error) throw dists.error;
    const nombresProd = prods.data.map((p) => p.nombre);
    const nombresDist = dists.data.map((d) => d.nombre);

    const respuesta = await claude.messages.create({
      model: 'claude-opus-5-5', // las hojas son manuscritas: modelo grande
      max_tokens: 16000,
      output_config: {
        format: {
          type: 'json_schema',
          schema: tipo === 'turno' ? esquemaTurno(nombresProd) : esquemaAlbaran(nombresProd, nombresDist),
        },
      },
      messages: [
        {
          role: 'user',
          content: [
            { type: 'image', source: { type: 'base64', media_type: 'image/jpeg', data: imagen } },
            { type: 'text', text: tipo === 'turno' ? INSTRUCCIONES.turno(nombresProd) : INSTRUCCIONES.albaran(nombresProd, nombresDist) },
          ],
        },
      ],
    });
    if (respuesta.stop_reason === 'refusal') return responder({ error: 'No se ha podido leer la foto' }, 422);
    const bloque = respuesta.content.find((b) => b.type === 'text');
    if (!bloque || bloque.type !== 'text') throw new Error('Respuesta sin texto');
    const leido = JSON.parse(bloque.text);

    // Nombres → ids de la gasolinera (la app rellena el formulario con ellos)
    const idProd = (n: string) => prods.data.find((p) => p.nombre === n)?.id ?? null;
    if (tipo === 'turno') {
      leido.productos = leido.productos.map((p: { producto: string }) => ({ ...p, producto_id: idProd(p.producto) }));
    } else {
      leido.distribuidor_id = dists.data.find((d) => d.nombre === leido.distribuidor)?.id ?? null;
      leido.lineas = leido.lineas.map((l: { producto: string }) => ({ ...l, producto_id: idProd(l.producto) }));
    }
    return responder(leido);
  } catch (e) {
    console.error(e);
    return responder({ error: 'No se ha podido leer la foto' }, 500);
  }
});
