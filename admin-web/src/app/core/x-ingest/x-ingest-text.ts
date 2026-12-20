/**
 * Utilidades para convertir un post de X en una publicación de «Para ti».
 * La Edge Function ya limpia lo nuevo al importar; esto cubre borradores
 * antiguos y las acciones manuales («Limpiar texto», «Sugerir título»).
 */

export function decodeHtmlEntities(text: string): string {
  return text
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, '&');
}

function tidy(text: string): string {
  return text
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .replace(/[ \t]{2,}/g, ' ')
    .trim();
}

/** Entidades HTML y enlaces cortos t.co sueltos (los de la foto, sobre todo). */
export function cleanTweetText(text: string): string {
  return tidy(decodeHtmlEntities(text).replace(/https?:\/\/t\.co\/\w+/g, ''));
}

/**
 * Quita el «ruido de red social»: enlaces, y el bloque final de hashtags y
 * menciones. Los #/@ que forman parte de una frase se conservan sin el símbolo.
 */
export function stripSocialNoise(text: string): string {
  let out = cleanTweetText(text).replace(/https?:\/\/\S+/g, '');
  // Bloque final de hashtags/menciones (una o varias líneas).
  out = out.replace(/(\s*[#@][\p{L}\p{N}_]+[\s.,·|]*)+$/u, '');
  // Dentro del texto: #SemanaSanta → SemanaSanta, @hermandad → hermandad.
  out = out.replace(/(^|\s)[#@]([\p{L}\p{N}_]+)/gu, '$1$2');
  // Separadores decorativos al principio o final de línea: «TÍTULO |».
  out = out.replace(SEPARATOR_EDGES, '');
  return tidy(out);
}

/** «|», «│», «·», «•», «—» sueltos al borde de una línea. */
const SEPARATOR_EDGES = /^[ \t]*[|│¦·•—–][ \t]*|[ \t]*[|│¦·•—–][ \t]*$/gmu;

function trimSeparators(text: string): string {
  return text.replace(/^[\s|│¦·•—–\-:]+|[\s|│¦·•—–\-:.]+$/gu, '').trim();
}

/** Abreviaturas cofrades que llevan punto y no cierran frase. */
const ABBREVIATIONS = new Set([
  'ntra', 'ntro', 'nra', 'nro', 'sra', 'sr', 'sto', 'sta', 'stma', 'stmo', 'hdad', 'hno', 'hna',
  'pza', 'avda', 'c', 'd', 'dña', 'dª', 'rvdo', 'mons', 'fr', 'p', 'pdre', 'nª', 'sª', 'etc', 'aprox',
]);

/** Primera frase de una línea, sin cortar en «Ntra.», «Sra.», «Hdad.»… */
function firstSentence(line: string): string {
  const re = /[.!?:](?=\s|$)/g;
  let match: RegExpExecArray | null;
  while ((match = re.exec(line))) {
    const end = match.index + 1;
    if (end < 12) continue;
    const word = line.slice(0, match.index).split(/\s+/).pop()?.toLowerCase() ?? '';
    if (match[0] === '.' && ABBREVIATIONS.has(word)) continue;
    return line.slice(0, end);
  }
  return line;
}

function withoutEmoji(text: string): string {
  return text.replace(/[\p{Extended_Pictographic}\u{FE0F}\u{200D}]/gu, '').replace(/\s{2,}/g, ' ').trim();
}

/** Primera frase con sustancia, recortada a ~110 caracteres. */
export function suggestTitle(text: string): string {
  const clean = stripSocialNoise(text);
  const lines = clean
    .split('\n')
    .map((l) => trimSeparators(withoutEmoji(l)))
    .filter((l) => l.length >= 3);
  let head = lines[0] ?? '';
  // Antetítulo corto («DESCONTANDO SEMANAS |»): se une con la línea siguiente.
  if (head.length < 28 && lines[1] && !/[.!?]$/.test(head)) {
    head = `${head} · ${lines[1]}`;
  }
  const sentence = firstSentence(head);
  const trimmed = trimSeparators(sentence);
  if (trimmed.length <= 110) return trimmed;
  const cut = trimmed.slice(0, 107);
  const space = cut.lastIndexOf(' ');
  return `${cut.slice(0, space > 60 ? space : 107)}…`;
}

export type TwimgSize = 'thumb' | 'small' | 'medium' | 'large' | 'orig';

/**
 * Variante de una imagen de X (pbs.twimg.com) con el tamaño pedido.
 * X sirve la misma foto en varias calidades cambiando `name`. Otras URLs no se tocan.
 */
export function twimgVariant(url: string, size: TwimgSize): string {
  if (!url) return url;
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return url;
  }
  if (parsed.hostname !== 'pbs.twimg.com') return url;
  const ext = parsed.pathname.match(/\.(jpe?g|png|webp)$/i);
  if (ext) {
    parsed.pathname = parsed.pathname.slice(0, -ext[0].length);
    parsed.searchParams.set('format', ext[1].toLowerCase() === 'jpeg' ? 'jpg' : ext[1].toLowerCase());
  }
  if (!parsed.searchParams.has('format')) return url;
  parsed.searchParams.set('name', size);
  return parsed.toString();
}

/** Misma foto aunque cambie el tamaño pedido (para comparar). */
export function samePhoto(a: string, b: string): boolean {
  return twimgVariant(a, 'large') === twimgVariant(b, 'large');
}

/** Fotos del post en calidad grande (portada y montón de Para ti). */
export function tweetPhotos(media: Array<Record<string, string>>): string[] {
  const urls: string[] = [];
  for (const item of media) {
    const raw =
      item['type'] === 'photo' || item['type'] === 'image'
        ? item['url'] || item['previewUrl']
        : item['previewUrl'];
    if (!raw) continue;
    const url = twimgVariant(raw, 'large');
    if (!urls.includes(url)) urls.push(url);
  }
  return urls;
}

export interface TweetVideo {
  /** MP4 de video.twimg.com (mejor calidad que dio X). */
  url: string;
  /** Fotograma de X (grande) para el póster. */
  posterUrl: string | null;
  durationMs: number | null;
  isGif: boolean;
}

/**
 * Primer vídeo/GIF del post con MP4. Los borradores importados antes de
 * pedir `variants` a X no lo traen: solo tienen el fotograma.
 */
export function tweetVideo(media: Array<Record<string, string>>): TweetVideo | null {
  for (const item of media) {
    const type = item['type'];
    if (type !== 'video' && type !== 'animated_gif') continue;
    const url = item['videoUrl'];
    if (!url || !/^https:\/\/video\.twimg\.com\//i.test(url)) continue;
    const duration = Number(item['durationMs']);
    return {
      url,
      posterUrl: item['previewUrl'] ? twimgVariant(item['previewUrl'], 'large') : null,
      durationMs: Number.isFinite(duration) && duration > 0 ? duration : null,
      isGif: type === 'animated_gif',
    };
  }
  return null;
}

/** El post traía vídeo pero el borrador no tiene el MP4 (importado antes). */
export function tweetHasVideoWithoutMp4(media: Array<Record<string, string>>): boolean {
  return media.some(
    (item) => (item['type'] === 'video' || item['type'] === 'animated_gif') && !item['videoUrl'],
  );
}

/** «0:42» */
export function formatDuration(ms: number | null): string {
  if (!ms) return '';
  const total = Math.round(ms / 1000);
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`;
}

/** Miniatura ligera para los selectores. */
export function photoThumb(url: string): string {
  return twimgVariant(url, 'small');
}

/** Prompt para que ChatGPT convierta el post en una publicación de Para ti. */
export function buildParaTiPrompt(input: {
  hermandadName: string;
  handle: string;
  text: string;
  postedAt: string | null;
  sourceUrl: string | null;
}): string {
  const when = input.postedAt
    ? new Date(input.postedAt).toLocaleDateString('es-ES', {
        day: 'numeric',
        month: 'long',
        year: 'numeric',
      })
    : 'fecha desconocida';
  return `Eres redactor de Cofradeo, una app cofrade de Sevilla. Convierte este post de X de la ${input.hermandadName} (@${input.handle}, publicado el ${when}) en una publicación breve para la sección «Para ti» de la app.

Estilo:
- Español de España, tono cercano pero sobrio y respetuoso con el lenguaje cofrade.
- Entre 40 y 180 palabras. Lo esencial primero: qué, quién, cuándo y dónde.
- Párrafos separados por una línea en blanco. Puedes usar **negrita** para nombres y fechas clave.
- Sin hashtags, sin menciones con @, sin enlaces y sin emojis.
- No inventes nada que no esté en el post. Si falta un dato (hora, lugar…), no lo menciones.

Devuélveme SOLO un bloque de código JSON con estas claves:
- "titulo": titular, máximo 110 caracteres, sin punto final
- "cuerpo": el texto con el formato indicado

Post original:
"""
${input.text.trim()}
"""${input.sourceUrl ? `\nEnlace: ${input.sourceUrl}` : ''}`;
}
