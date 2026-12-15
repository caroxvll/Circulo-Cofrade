import { organizerMatchScore } from '../../core/hermandad/season-acts';
import { normalizeText } from './event-import.parser';

/**
 * Detección de eventos repetidos al importar.
 * Versión Dart en lib/features/calendar/utils/event_import_parser.dart
 * (`findImportDuplicate`): si cambias una regla, cámbiala en los dos sitios.
 */

/** Lo mínimo de un evento para comparar (ya existente o ficha del borrador). */
export interface DupCandidate {
  title: string;
  eventType: string;
  organizer: string;
  hermandadTopicId: string | null;
  /** yyyy-mm-dd del primer día. */
  startDay: string;
  /** yyyy-mm-dd del último día (igual que startDay si es de un día). */
  endDay: string;
}

/** Palabras que no distinguen un acto de otro («Solemne», «Ntra. Sra.», artículos…). */
const TITLE_STOP_WORDS = new Set([
  'a', 'al', 'de', 'del', 'la', 'las', 'el', 'los', 'y', 'e', 'en', 'con', 'por', 'para',
  'solemne', 'solemnes', 'tradicional', 'devoto', 'devota', 'piadoso', 'piadosa',
  'honor', 'gran', 'extraordinario', 'extraordinaria',
  'nuestra', 'nuestro', 'ntra', 'ntro', 'nra', 'senora', 'senor', 'sra', 'sr',
  'santa', 'santo', 'sta', 'sto', 'santisima', 'santisimo', 'stma', 'stmo',
  'maria', 'virgen', 'hermandad', 'hdad', 'cofradia',
]);

export function titleTokens(title: string): string[] {
  return normalizeText(title)
    .replace(/[^a-z0-9ñ\s]/g, ' ')
    .split(/\s+/)
    .filter((w) => w && !TITLE_STOP_WORDS.has(w));
}

/** Títulos iguales o casi: mismas palabras clave, una contenida en la otra, o ≥ 75 % en común. */
export function similarTitles(a: string, b: string): boolean {
  const ta = new Set(titleTokens(a));
  const tb = new Set(titleTokens(b));
  if (!ta.size || !tb.size) return normalizeText(a) === normalizeText(b);
  let common = 0;
  for (const w of ta) if (tb.has(w)) common++;
  const smaller = Math.min(ta.size, tb.size);
  if (common === smaller && smaller >= 2) return true;
  if (common === ta.size && common === tb.size) return true;
  const union = ta.size + tb.size - common;
  return common / union >= 0.75;
}

function sameOrganizer(a: DupCandidate, b: DupCandidate): boolean {
  if (a.hermandadTopicId && b.hermandadTopicId) return a.hermandadTopicId === b.hermandadTopicId;
  if (!a.organizer.trim() || !b.organizer.trim()) return false;
  return (
    normalizeText(a.organizer) === normalizeText(b.organizer) ||
    organizerMatchScore(a.organizer, b.organizer) > 0
  );
}

function daysOverlap(a: DupCandidate, b: DupCandidate): boolean {
  return a.startDay <= b.endDay && b.startDay <= a.endDay;
}

/**
 * Se avisa como repetido si coinciden los días y además el título es igual o muy
 * parecido, o es de la misma hermandad (sea del tipo que sea: dos actos de una
 * hermandad el mismo día casi siempre son el mismo, y si no, se marca a mano).
 */
export function isSameEvent(a: DupCandidate, b: DupCandidate): boolean {
  if (!a.startDay || !b.startDay || !daysOverlap(a, b)) return false;
  if (similarTitles(a.title, b.title)) return true;
  return sameOrganizer(a, b);
}

/** «Ya existe «Título» el 05/12 a las 20:00 (pendiente de revisión).» */
export function duplicateLabel(event: {
  title: string;
  startsAt: string;
  startDay: string;
  status?: string;
}): string {
  const d = new Date(event.startsAt);
  const pad = (n: number) => String(n).padStart(2, '0');
  const when = Number.isNaN(d.getTime())
    ? event.startDay
    : `${pad(d.getDate())}/${pad(d.getMonth() + 1)} a las ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  const pending = event.status === 'pending_review' ? ' (pendiente de revisión)' : '';
  return `Ya existe «${event.title}» el ${when}${pending}.`;
}

export function findDuplicate<T extends DupCandidate>(row: DupCandidate, others: T[]): T | null {
  return others.find((o) => isSameEvent(row, o)) ?? null;
}
