import { CALENDAR_EVENT_TYPES, CalendarEventType } from '../../core/events/events.models';

/** Evento interpretado desde texto pegado (antes de revisar en la vista previa). */
export interface ParsedImportEvent {
  title: string;
  description: string;
  organizer: string;
  titular: string;
  location: string;
  eventType: CalendarEventType;
  /** yyyy-mm-dd o '' si no se pudo leer. */
  date: string;
  /** Último día (yyyy-mm-dd) si la fecha es un rango («del 5 al 8 de…»); si no, ''. */
  endDate: string;
  /** HH:mm o '' si está por confirmar / no se pudo leer. */
  time: string;
  /** HH:mm de fin (opcional). */
  endTime: string;
  /** Texto original de fecha/hora, para mostrar si no se entendió. */
  rawDate: string;
  rawTime: string;
  warnings: string[];
}

type FieldKey =
  | 'title'
  | 'description'
  | 'organizer'
  | 'titular'
  | 'location'
  | 'date'
  | 'time'
  | 'type';

/** Etiquetas aceptadas (sin tildes, en minúscula) → campo. */
const FIELD_ALIASES: Record<string, FieldKey> = {
  titulo: 'title',
  nombre: 'title',
  descripcion: 'description',
  subtitulo: 'description',
  hermandad: 'organizer',
  organizador: 'organizer',
  organiza: 'organizer',
  cofradia: 'organizer',
  titular: 'titular',
  titulares: 'titular',
  lugar: 'location',
  ubicacion: 'location',
  sitio: 'location',
  fecha: 'date',
  dia: 'date',
  hora: 'time',
  horario: 'time',
  tipo: 'type',
};

const MONTHS: Record<string, number> = {
  enero: 1,
  febrero: 2,
  marzo: 3,
  abril: 4,
  mayo: 5,
  junio: 6,
  julio: 7,
  agosto: 8,
  septiembre: 9,
  setiembre: 9,
  octubre: 10,
  noviembre: 11,
  diciembre: 12,
};

/** Palabras del título/descripción → tipo. El orden importa (más específico primero). */
const TYPE_KEYWORDS: { type: CalendarEventType; words: string[] }[] = [
  { type: 'via_crucis_consejo', words: ['via crucis del consejo', 'via crucis oficial'] },
  { type: 'via_crucis', words: ['via crucis', 'viacrucis'] },
  { type: 'besamanos', words: ['besamanos', 'besamano'] },
  { type: 'besapies', words: ['besapies', 'besapie'] },
  { type: 'quinario', words: ['quinario'] },
  { type: 'triduo', words: ['triduo'] },
  { type: 'pregon', words: ['pregon', 'exaltacion'] },
  { type: 'concierto', words: ['concierto', 'certamen'] },
  { type: 'traslado', words: ['traslado'] },
  { type: 'procesion', words: ['procesion', 'estacion de penitencia'] },
  { type: 'gloria', words: ['gloria', 'rosario de la aurora', 'salida extraordinaria'] },
  { type: 'ensayo', words: ['ensayo'] },
  { type: 'iguala', words: ['iguala'] },
  { type: 'muda', words: ['muda'] },
  { type: 'desarma', words: ['desarma'] },
  { type: 'retranqueo', words: ['retranqueo'] },
  {
    type: 'culto',
    words: [
      'salutacion',
      'funcion',
      'misa',
      'eucaristia',
      'novena',
      'septenario',
      'octavario',
      'vigilia',
      'adoracion',
      'jubileo',
    ],
  },
];

export function normalizeText(value: string): string {
  return value
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .trim();
}

/**
 * Interpreta texto con bloques tipo:
 *   Título: …
 *   Descripción: …
 *   Hermandad: …
 *   Fecha: 7 de diciembre de 2026
 *   Hora: 20:30 | Por confirmar
 * Cada «Título:» abre un evento nuevo. Las líneas sin etiqueta se suman al campo anterior.
 */
export function parseEventsText(raw: string, now = new Date()): ParsedImportEvent[] {
  const fromJson = parseEventsJson(raw, now);
  if (fromJson) return fromJson;

  const blocks: Partial<Record<FieldKey, string>>[] = [];
  let current: Partial<Record<FieldKey, string>> | null = null;
  let lastKey: FieldKey | null = null;

  for (const rawLine of raw.replace(/\r/g, '').split('\n')) {
    const line = rawLine.trim();
    if (!line) continue;
    if (/^[-–—=_*·•]{3,}$/.test(line)) {
      // Separador visual entre eventos.
      current = null;
      lastKey = null;
      continue;
    }

    const match = line.match(/^[-•*·]?\s*([A-Za-zÁÉÍÓÚÜÑáéíóúüñ ]{2,20})\s*:\s*(.*)$/);
    const key = match ? FIELD_ALIASES[normalizeText(match[1])] : undefined;

    if (key) {
      const value = match![2].trim();
      if (!current || key === 'title' || current[key] !== undefined) {
        current = {};
        blocks.push(current);
      }
      current[key] = value;
      lastKey = key;
      continue;
    }

    // Línea suelta: continuación del campo anterior (p. ej. descripción en varias líneas).
    if (current && lastKey) {
      const sep = lastKey === 'description' ? '\n' : ' ';
      current[lastKey] = `${current[lastKey] ?? ''}${current[lastKey] ? sep : ''}${line}`;
    }
  }

  return blocks
    .filter((b) => Object.values(b).some((v) => (v ?? '').trim()))
    .map((b) => toParsedEvent(b, now));
}

/** Claves del JSON (ChatGPT) → campo. Se comparan sin tildes y con «_». */
const JSON_ALIASES: Record<string, FieldKey | 'endDate' | 'endTime'> = {
  titulo: 'title',
  title: 'title',
  nombre: 'title',
  descripcion: 'description',
  description: 'description',
  tipo: 'type',
  type: 'type',
  hermandad: 'organizer',
  organizador: 'organizer',
  organizer: 'organizer',
  titular: 'titular',
  titulares: 'titular',
  lugar: 'location',
  location: 'location',
  fecha: 'date',
  fecha_inicio: 'date',
  date: 'date',
  fecha_fin: 'endDate',
  hasta: 'endDate',
  end_date: 'endDate',
  hora: 'time',
  hora_inicio: 'time',
  time: 'time',
  hora_fin: 'endTime',
  end_time: 'endTime',
};

/**
 * JSON de ChatGPT: array de objetos, objeto con un array dentro ({ "eventos": [...] })
 * o un solo objeto. Admite que venga envuelto en ```json … ``` o con texto alrededor.
 * Devuelve null si el texto no es JSON (entonces se usa el formato «Campo: valor»).
 */
export function parseEventsJson(raw: string, now = new Date()): ParsedImportEvent[] | null {
  const json = extractJson(raw);
  if (!json || typeof json !== 'object') return null;
  let list: unknown[];
  if (Array.isArray(json)) {
    list = json;
  } else {
    const inner = Object.values(json as Record<string, unknown>).find(Array.isArray);
    list = inner ? (inner as unknown[]) : [json];
  }
  const out: ParsedImportEvent[] = [];
  for (const item of list) {
    if (!item || typeof item !== 'object' || Array.isArray(item)) continue;
    const fields: Partial<Record<FieldKey | 'endDate' | 'endTime', string>> = {};
    for (const [k, v] of Object.entries(item as Record<string, unknown>)) {
      const key = JSON_ALIASES[normalizeText(k).replace(/[\s-]+/g, '_')];
      if (!key || v == null) continue;
      fields[key] = Array.isArray(v) ? v.map(String).join(', ') : String(v).trim();
    }
    const block: Partial<Record<FieldKey, string>> = { ...fields };
    delete (block as Record<string, unknown>)['endDate'];
    delete (block as Record<string, unknown>)['endTime'];
    if (fields.endDate && fields.date && fields.endDate !== fields.date) {
      block.date = `${fields.date} al ${fields.endDate}`;
    }
    if (fields.endTime && fields.time && !isTbd(fields.time)) {
      block.time = `${fields.time} a ${fields.endTime}`;
    }
    if (Object.values(block).some((v) => (v ?? '').trim())) out.push(toParsedEvent(block, now));
  }
  return out;
}

export function extractJson(text: string): unknown | null {
  const fenced = text.match(/```(?:json)?\s*([\s\S]*?)```/i);
  const candidate = (fenced ? fenced[1] : text).trim();
  const start = candidate.search(/[[{]/);
  if (start === -1) return null;
  const end = candidate.lastIndexOf(candidate[start] === '[' ? ']' : '}');
  if (end <= start) return null;
  const slice = candidate.slice(start, end + 1);
  try {
    return JSON.parse(slice);
  } catch {
    // Copiado a mano, a veces llegan saltos de línea reales dentro de las cadenas.
    try {
      return JSON.parse(escapeRawNewlinesInStrings(slice));
    } catch {
      return null;
    }
  }
}

/** Cambia saltos de línea y tabuladores literales dentro de cadenas JSON por \n y \t. */
function escapeRawNewlinesInStrings(json: string): string {
  let out = '';
  let inString = false;
  let escaped = false;
  for (const ch of json) {
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      } else if (ch === '\n') {
        out += '\\n';
        continue;
      } else if (ch === '\r') {
        continue;
      } else if (ch === '\t') {
        out += '\\t';
        continue;
      }
    } else if (ch === '"') {
      inString = true;
    }
    out += ch;
  }
  return out;
}

/**
 * Instrucciones para pegar en ChatGPT junto al cartel. Llevan la fecha de hoy,
 * los tipos válidos y los nombres de hermandad tal y como están en Cofradeo.
 * Mantener igual que `buildChatGptEventPrompt` en la app (event_import_parser.dart).
 */
export function buildChatGptPrompt(hermandadNames: string[], now = new Date()): string {
  const today = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
  const types = CALENDAR_EVENT_TYPES.map((t) => t.value).join(', ');
  const names = [...new Set(hermandadNames.map((n) => n.trim()).filter(Boolean))].sort((a, b) =>
    a.localeCompare(b, 'es'),
  );
  const list = names.length
    ? `\nHermandades dadas de alta en Cofradeo. Si la del cartel es una de estas, escribe el nombre EXACTAMENTE así:\n${names.map((n) => `- ${n}`).join('\n')}\n`
    : '';
  return `Te voy a pasar uno o varios carteles o textos de actos cofrades (cultos, besamanos, procesiones, conciertos, pregones…). Extrae TODOS los actos que aparezcan. Si un acto dura varios días seguidos (besamanos, besapiés, quinario, triduo, novena…), ponlo UNA sola vez con "fecha" y "fecha_fin"; los actos distintos (p. ej. la función principal tras un quinario) van por separado.

Hoy es ${today}. Si no se indica el año, usa la próxima fecha futura que corresponda.
${list}
Devuélveme SOLO un bloque de código JSON (sin explicaciones) con un array, un objeto por acto, con estas claves:
- "titulo": nombre del acto, máximo 120 caracteres (obligatorio). Ej.: "Solemne Besamanos a Nuestra Señora del Carmen"
- "tipo": uno de estos valores exactos: ${types}. Si dudas, "culto" para actos religiosos y "evento" para el resto
- "hermandad": hermandad que lo organiza, o ""
- "titular": imagen titular a la que se dedica el acto, o ""
- "lugar": templo, capilla o sitio, o ""
- "fecha": AAAA-MM-DD (obligatorio)
- "fecha_fin": AAAA-MM-DD solo si dura varios días, si no ""
- "hora": HH:MM en 24 h, o "" si no aparece o está por confirmar
- "hora_fin": HH:MM o ""
- "descripcion": una o dos frases sobrias que expliquen el acto, sin inventar datos (máximo 600 caracteres)

No inventes datos: si algo no se lee bien, déjalo vacío "" para que yo lo revise.

Ejemplo de respuesta:
\`\`\`json
[
  {"titulo": "Solemne Besamanos a Nuestra Señora del Carmen", "tipo": "besamanos", "hermandad": "Hermandad del Carmen", "titular": "Nuestra Señora del Carmen", "lugar": "Capilla del Carmen", "fecha": "2026-12-05", "fecha_fin": "2026-12-08", "hora": "10:00", "hora_fin": "14:00", "descripcion": "La hermandad celebra el tradicional besamanos de su titular mariana."}
]
\`\`\``;
}

function toParsedEvent(
  block: Partial<Record<FieldKey, string>>,
  now: Date,
): ParsedImportEvent {
  const warnings: string[] = [];
  const title = clean(block.title);
  const description = (block.description ?? '').trim();
  const rawDate = clean(block.date);
  const rawTime = clean(block.time);

  const range = parseDateRange(rawDate, now);
  const date = range.start;
  const times = parseTimes(rawTime);

  if (!title) warnings.push('Falta el título.');
  if (!date) {
    warnings.push(rawDate ? `No entiendo la fecha «${rawDate}».` : 'Falta la fecha.');
  }
  if (!times.start) {
    warnings.push(
      rawTime && !isTbd(rawTime)
        ? `No entiendo la hora «${rawTime}».`
        : 'Hora por confirmar.',
    );
  }

  const explicitType = parseTypeLabel(block.type);
  if (block.type && !explicitType) {
    warnings.push(`Tipo «${block.type}» no reconocido; revisa el tipo.`);
  }

  return {
    title,
    description,
    organizer: clean(block.organizer),
    titular: clean(block.titular),
    location: clean(block.location),
    eventType: explicitType ?? guessEventType(`${title}\n${description}`),
    date,
    endDate: range.end,
    time: times.start,
    endTime: times.end,
    rawDate,
    rawTime,
    warnings,
  };
}

function clean(value: string | undefined): string {
  return (value ?? '').replace(/\s+/g, ' ').replace(/[.\s]+$/, '').trim();
}

export function isTbd(value: string): boolean {
  const n = normalizeText(value);
  return !n || /(confirmar|determinar|definir|pendiente|tbd|por fijar|\?)/.test(n);
}

function parseTypeLabel(raw: string | undefined): CalendarEventType | null {
  const n = normalizeText(raw ?? '').replace(/[\s_]+/g, ' ');
  if (!n) return null;
  for (const t of CALENDAR_EVENT_TYPES) {
    if (
      n === t.value.replace(/_/g, ' ') ||
      n === normalizeText(t.label) ||
      n === normalizeText(t.cellLabel)
    ) {
      return t.value;
    }
  }
  return null;
}

export function guessEventType(text: string): CalendarEventType {
  const n = normalizeText(text);
  for (const entry of TYPE_KEYWORDS) {
    if (entry.words.some((w) => new RegExp(`\\b${w}`).test(n))) return entry.type;
  }
  return 'evento';
}

/** «7 de diciembre de 2026», «sábado 7 de diciembre», «07/12/2026», «2026-12-07». */
export function parseSpanishDate(raw: string, now = new Date()): string {
  const n = normalizeText(raw);
  if (!n) return '';

  let y: number | null = null;
  let m: number | null = null;
  let d: number | null = null;

  let hit = n.match(/(\d{4})-(\d{1,2})-(\d{1,2})/);
  if (hit) {
    [y, m, d] = [Number(hit[1]), Number(hit[2]), Number(hit[3])];
  } else if ((hit = n.match(/(\d{1,2})[/.-](\d{1,2})(?:[/.-](\d{2,4}))?/))) {
    d = Number(hit[1]);
    m = Number(hit[2]);
    y = hit[3] ? Number(hit[3]) : null;
  } else if ((hit = n.match(/(\d{1,2})\s*(?:de\s+)?([a-z]+)(?:\s*(?:de|del)?\s*(\d{4}))?/))) {
    d = Number(hit[1]);
    m = monthFromWord(hit[2]);
    y = hit[3] ? Number(hit[3]) : null;
  }

  if (!d || !m || m < 1 || m > 12 || d < 1 || d > 31) return '';
  if (y !== null && y < 100) y += 2000;
  if (y === null) {
    // Sin año: el próximo que caiga (hoy incluido).
    y = now.getFullYear();
    const candidate = new Date(y, m - 1, d);
    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    if (candidate < today) y += 1;
  }
  const check = new Date(y, m - 1, d);
  if (check.getMonth() !== m - 1 || check.getDate() !== d) return '';
  return `${y}-${pad(m)}-${pad(d)}`;
}

/**
 * Fecha simple o rango: «del 5 al 8 de diciembre de 2026», «5-8 de diciembre»,
 * «del 30 de noviembre al 2 de diciembre», «5/12/2026 - 8/12/2026».
 * Devuelve `end` vacío si no es un rango.
 */
export function parseDateRange(raw: string, now = new Date()): { start: string; end: string } {
  const n = normalizeText(raw);
  if (!n) return { start: '', end: '' };

  const parts = n.split(
    /\s+(?:al|a|hasta(?:\s+el)?)\s+|\s+[-–—]\s+|(?<=^\D*\d{1,2})\s*[-–—]\s*(?=\d{1,2}\s+(?:de\s+)?[a-z])/,
  );
  if (parts.length === 2) {
    const startRaw = parts[0].replace(/^(?:del|desde(?:\s+el)?|el|de)\s+/, '').trim();
    const end = parseSpanishDate(parts[1], now);
    if (end) {
      const [ey, em] = end.split('-').map(Number);
      let start = '';
      const dayOnly = startRaw.match(/^\D*(\d{1,2})\D*$/);
      if (dayOnly) {
        // «del 5 al 8 de diciembre»: hereda mes y año del final.
        let y = ey;
        let m = em;
        const d = Number(dayOnly[1]);
        if (`${y}-${pad(m)}-${pad(d)}` > end) {
          m -= 1;
          if (m === 0) {
            m = 12;
            y -= 1;
          }
        }
        start = validDate(y, m, d);
      } else {
        // Trae mes pero quizá no año: usa el del final (o el anterior si queda después).
        const hasYear = /\d{4}|\d{1,2}[/.-]\d{1,2}[/.-]\d{2}/.test(startRaw);
        start = parseSpanishDate(hasYear ? startRaw : `${startRaw} de ${ey}`, now);
        if (!start && !hasYear) start = parseSpanishDate(`${startRaw}/${ey}`, now);
        if (start && !hasYear && start > end) {
          start = `${Number(start.slice(0, 4)) - 1}${start.slice(4)}`;
        }
      }
      if (start && start <= end) {
        return { start, end: start === end ? '' : end };
      }
    }
  }
  return { start: parseSpanishDate(raw, now), end: '' };
}

function validDate(y: number, m: number, d: number): string {
  const check = new Date(y, m - 1, d);
  if (check.getFullYear() !== y || check.getMonth() !== m - 1 || check.getDate() !== d) return '';
  return `${y}-${pad(m)}-${pad(d)}`;
}

/** «20:30», «20.30 h», «20h», «de 18:00 a 21:00», «Por confirmar». */
export function parseTimes(raw: string): { start: string; end: string } {
  const n = normalizeText(raw);
  if (isTbd(n)) return { start: '', end: '' };
  const found: string[] = [];
  const re = /(\d{1,2})(?:\s*[:.h]\s*(\d{2}))?\s*(?:h|horas|hrs)?\b/g;
  let hit: RegExpExecArray | null;
  while ((hit = re.exec(n)) && found.length < 2) {
    const h = Number(hit[1]);
    const min = hit[2] ? Number(hit[2]) : 0;
    if (h > 23 || min > 59) continue;
    // Un número suelto sin «h» ni minutos solo vale si es lo único escrito.
    if (!hit[2] && !/h/.test(hit[0]) && n.replace(/\D/g, '') !== hit[1]) continue;
    found.push(`${pad(h)}:${pad(min)}`);
  }
  const start = found[0] ?? '';
  const end = found[1] && found[1] > start ? found[1] : '';
  return { start, end };
}

/** «diciembre», «dic», «dic.», «sept». */
function monthFromWord(word: string): number | null {
  if (MONTHS[word]) return MONTHS[word];
  if (word.length < 3) return null;
  const key = Object.keys(MONTHS).find((name) => name.startsWith(word));
  return key ? MONTHS[key] : null;
}

function pad(n: number): string {
  return String(n).padStart(2, '0');
}
