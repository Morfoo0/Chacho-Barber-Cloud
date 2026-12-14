import { GRID_SLOT_MINUTES } from "./agenda-time";

/** Bloque de una columna, en minutos desde medianoche. */
export interface Block {
  start: number;
  end: number;
}

/**
 * Reparte el ancho entre los bloques encimados de una columna, para que se vean
 * lado a lado: dos ocupan la mitad cada uno; tres a la vez, un tercio. Los que no
 * se enciman conservan todo el ancho. Devuelve los bloques ordenados por hora.
 */
export function arrangeSideBySide<T extends Block>(
  blocks: ReadonlyArray<T>,
): Array<T & { lane: number; lanes: number }> {
  const result: Array<T & { lane: number; lanes: number }> = [];
  let group: Array<T & { lane: number }> = [];
  // Fin del último bloque de cada carril del grupo.
  let laneEnds: number[] = [];

  function closeGroup() {
    const lanes = laneEnds.length;
    result.push(...group.map((block) => ({ ...block, lanes })));
    group = [];
    laneEnds = [];
  }

  for (const block of [...blocks].sort((a, b) => a.start - b.start || a.end - b.end)) {
    if (laneEnds.every((end) => end <= block.start)) closeGroup();
    const free = laneEnds.findIndex((end) => end <= block.start);
    const lane = free === -1 ? laneEnds.length : free;
    // Se dibuja con al menos una fila de alto, aunque dure menos.
    laneEnds[lane] = Math.max(block.end, block.start + GRID_SLOT_MINUTES);
    group.push({ ...block, lane });
  }
  closeGroup();
  return result;
}
