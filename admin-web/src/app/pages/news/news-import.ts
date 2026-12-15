import { NOTICIAS_RELATED_OPTIONS } from '../../core/news/news.models';
import { extractJson, normalizeText } from '../events/event-import.parser';

/** Noticia que devuelve ChatGPT, ya interpretada. */
export interface ParsedNews {
  title: string;
  body: string;
  /** id de NOTICIAS_RELATED_OPTIONS o ''. */
  relatedForumId: string;
  /** Hermandad protagonista (para ofrecer su escudo como portada) o ''. */
  hermandad: string;
}

/**
 * Instrucciones para pegar en ChatGPT junto a la fuente (comunicado, cartel,
 * texto de redes…). Llevan la fecha de hoy, las etiquetas y las hermandades.
 */
export function buildNewsPrompt(hermandadNames: string[], now = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  const today = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
  const tags = NOTICIAS_RELATED_OPTIONS.map((o) => `"${o.id}" (${o.label})`).join(', ');
  const names = [...new Set(hermandadNames.map((n) => n.trim()).filter(Boolean))].sort((a, b) =>
    a.localeCompare(b, 'es'),
  );
  const list = names.length
    ? `\nHermandades dadas de alta en Cofradeo. Si la noticia trata de una de estas, escribe su nombre EXACTAMENTE así en "hermandad":\n${names.map((n) => `- ${n}`).join('\n')}\n`
    : '';
  return `Eres redactor de Cofradeo, una app de noticias cofrades de Sevilla. Te voy a pasar una o varias fuentes (comunicados, carteles, textos de redes sociales o enlaces) y quiero que redactes UNA noticia por cada asunto distinto.

Hoy es ${today}.
${list}
Estilo:
- Español de España, tono informativo, sobrio y respetuoso con el lenguaje cofrade (titulares, hermandades, cultos…).
- Entre 120 y 350 palabras. Primer párrafo con lo esencial: qué, quién, cuándo y dónde.
- Formato: párrafos separados por una línea en blanco. Puedes usar **negrita** para nombres y fechas clave, _cursiva_ para títulos de obras, listas con "- " para horarios o cultos y citas con "> ".
- No uses títulos con # ni emojis. No inventes datos que no estén en la fuente: si falta algo (hora, lugar…), no lo menciones.

Devuélveme SOLO un bloque de código JSON (sin explicaciones): un array con un objeto por noticia, con estas claves:
- "titulo": titular de la noticia, máximo 120 caracteres, sin punto final
- "cuerpo": el texto de la noticia con el formato indicado
- "etiqueta": una de estas: ${tags}, o "" si ninguna encaja
- "hermandad": la hermandad protagonista, o "" si no hay una concreta

Ejemplo de respuesta:
\`\`\`json
[
  {"titulo": "La Hermandad del Carmen celebra el besamanos de su titular", "cuerpo": "La **Hermandad del Carmen** celebrará del 5 al 8 de diciembre el tradicional besamanos…", "etiqueta": "hermandades", "hermandad": "Hermandad del Carmen"}
]
\`\`\``;
}

function pick(obj: Record<string, unknown>, keys: string[]): string {
  for (const [k, v] of Object.entries(obj)) {
    if (keys.includes(normalizeText(k)) && v != null) return String(v).trim();
  }
  return '';
}

function relatedFrom(raw: string): string {
  const n = normalizeText(raw);
  if (!n) return '';
  const hit = NOTICIAS_RELATED_OPTIONS.find(
    (o) => o.id === n || normalizeText(o.label) === n || normalizeText(o.label).includes(n),
  );
  return hit?.id ?? '';
}

/**
 * Interpreta la respuesta de ChatGPT: un objeto, un array de noticias o un objeto
 * con un array dentro ({ "noticias": [...] }). Si no hay JSON, usa la primera
 * línea como titular y el resto como cuerpo. Devuelve [] si el texto está vacío.
 */
export function parseNewsList(raw: string): ParsedNews[] {
  const text = raw.trim();
  if (!text) return [];
  const json = extractJson(text);
  if (json && typeof json === 'object') {
    const list = Array.isArray(json)
      ? json
      : (Object.values(json as Record<string, unknown>).find(Array.isArray) as unknown[] | undefined) ?? [json];
    const out: ParsedNews[] = [];
    for (const item of list) {
      if (!item || typeof item !== 'object' || Array.isArray(item)) continue;
      const obj = item as Record<string, unknown>;
      const news: ParsedNews = {
        title: pick(obj, ['titulo', 'title', 'titular']).replace(/\.$/, ''),
        body: pick(obj, ['cuerpo', 'body', 'texto', 'contenido']).replace(/\r/g, ''),
        relatedForumId: relatedFrom(pick(obj, ['etiqueta', 'tipo', 'tag', 'categoria'])),
        hermandad: pick(obj, ['hermandad', 'organizador', 'cofradia']),
      };
      if (news.title || news.body) out.push(news);
    }
    if (out.length) return out;
  }
  // Sin JSON: primera línea = titular (sin # ni **), resto = cuerpo.
  const lines = text.replace(/\r/g, '').split('\n');
  const title = lines.shift()!.replace(/^#+\s*/, '').replace(/\*\*/g, '').trim();
  return [{ title, body: lines.join('\n').trim(), relatedForumId: '', hermandad: '' }];
}
