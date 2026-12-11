export interface WebGridTemplate {
  id: string;
  name: string;
  isRowFirst: boolean;
  groups: number[]; // count of items in each row (if isRowFirst) or column (if !isRowFirst)
  groupWeights?: number[];
  itemWeights?: number[][];
}

function rowTpl(
  id: string,
  name: string,
  groups: number[],
  groupWeights?: number[],
  itemWeights?: number[][]
): WebGridTemplate {
  return { id, name, isRowFirst: true, groups, groupWeights, itemWeights };
}

function colTpl(
  id: string,
  name: string,
  groups: number[],
  groupWeights?: number[],
  itemWeights?: number[][]
): WebGridTemplate {
  return { id, name, isRowFirst: false, groups, groupWeights, itemWeights };
}

function splitBalanced(total: number, numGroups: number): number[] {
  const base = Math.floor(total / numGroups);
  const rem = total % numGroups;
  const out: number[] = [];
  for (let i = 0; i < numGroups; i++) {
    out.push(base + (i < rem ? 1 : 0));
  }
  return out;
}

export function getTemplatesForCount(count: number): WebGridTemplate[] {
  if (count <= 0) return [];
  if (count === 1) {
    return [rowTpl('1_full', 'Penuh', [1])];
  }

  switch (count) {
    case 2:
      return [
        rowTpl('2_1x2', '2 Kolom', [2]),
        rowTpl('2_2x1', '2 Baris', [1, 1]),
        rowTpl('2_top_big', 'Atas Besar', [1, 1], [1.6, 1.0]),
        rowTpl('2_bot_big', 'Bawah Besar', [1, 1], [1.0, 1.6]),
        rowTpl('2_left_big', 'Kiri Besar', [2], undefined, [[1.6, 1.0]]),
        rowTpl('2_right_big', 'Kanan Besar', [2], undefined, [[1.0, 1.6]]),
      ];
    case 3:
      return [
        rowTpl('3_1_2', '1 Atas 2 Bawah', [1, 2]),
        rowTpl('3_2_1', '2 Atas 1 Bawah', [2, 1]),
        rowTpl('3_1x3', '3 Kolom', [3]),
        rowTpl('3_3x1', '3 Baris', [1, 1, 1]),
        colTpl('3_l1_r2', '1 Kiri 2 Kanan', [1, 2]),
        colTpl('3_l2_r1', '2 Kiri 1 Kanan', [2, 1]),
        rowTpl('3_hero', 'Banner Utama', [1, 2], [1.6, 1.0]),
      ];
    case 4:
      return [
        rowTpl('4_2x2', 'Grid 2×2', [2, 2]),
        rowTpl('4_1_3', '1 Atas 3 Bawah', [1, 3], [1.4, 1.0]),
        rowTpl('4_3_1', '3 Atas 1 Bawah', [3, 1], [1.0, 1.4]),
        colTpl('4_l1_r3', '1 Kiri 3 Kanan', [1, 3], [1.4, 1.0]),
        colTpl('4_l3_r1', '3 Kiri 1 Kanan', [3, 1], [1.0, 1.4]),
        rowTpl('4_1x4', '4 Kolom', [4]),
        rowTpl('4_4x1', '4 Baris', [1, 1, 1, 1]),
      ];
    case 5:
      return [
        rowTpl('5_2_3', '2 Atas 3 Bawah', [2, 3]),
        rowTpl('5_3_2', '3 Atas 2 Bawah', [3, 2]),
        rowTpl('5_1_4', '1 Atas 4 Bawah', [1, 4], [1.5, 1.0]),
        rowTpl('5_4_1', '4 Atas 1 Bawah', [4, 1], [1.0, 1.5]),
        rowTpl('5_1_3_1', 'Tengah 3', [1, 3, 1]),
        rowTpl('5_2_1_2', 'Tengah Besar', [2, 1, 2], [1.0, 1.5, 1.0]),
        colTpl('5_l1_r4', '1 Kiri 4 Kanan', [1, 4], [1.5, 1.0]),
        rowTpl('5_1x5', '5 Kolom', [5]),
        rowTpl('5_5x1', '5 Baris', [1, 1, 1, 1, 1]),
      ];
    case 6:
      return [
        rowTpl('6_2x3', 'Grid 2×3', [3, 3]),
        rowTpl('6_3x2', 'Grid 3×2', [2, 2, 2]),
        rowTpl('6_1_5', '1 Atas 5 Bawah', [1, 5], [1.5, 1.0]),
        rowTpl('6_2_4', '2 Atas 4 Bawah', [2, 4]),
        rowTpl('6_4_2', '4 Atas 2 Bawah', [4, 2]),
        rowTpl('6_1_4_1', 'Tengah 4', [1, 4, 1]),
        rowTpl('6_1x6', '6 Kolom', [6]),
        rowTpl('6_6x1', '6 Baris', [1, 1, 1, 1, 1, 1]),
      ];
    case 7:
      return [
        rowTpl('7_3_4', '3 Atas 4 Bawah', [3, 4]),
        rowTpl('7_4_3', '4 Atas 3 Bawah', [4, 3]),
        rowTpl('7_2_3_2', 'Simetris 3 Baris', [2, 3, 2]),
        rowTpl('7_1_3_3', '1 Atas 6 Bawah', [1, 3, 3], [1.4, 1.0, 1.0]),
        rowTpl('7_3_1_3', 'Tengah Utama', [3, 1, 3], [1.0, 1.4, 1.0]),
        rowTpl('7_2_2_3', '3 Baris A', [2, 2, 3]),
        rowTpl('7_3_2_2', '3 Baris B', [3, 2, 2]),
      ];
    case 8:
      return [
        rowTpl('8_2x4', 'Grid 2×4', [4, 4]),
        rowTpl('8_4x2', 'Grid 4×2', [2, 2, 2, 2]),
        rowTpl('8_3_2_3', 'Simetris 3 Baris', [3, 2, 3]),
        rowTpl('8_2_4_2', 'Tengah 4', [2, 4, 2]),
        rowTpl('8_1_3_4', '1 Atas 7 Bawah', [1, 3, 4], [1.4, 1.0, 1.0]),
        rowTpl('8_3_3_2', '3 Baris A', [3, 3, 2]),
        rowTpl('8_2_3_3', '3 Baris B', [2, 3, 3]),
      ];
    case 9:
      return [
        rowTpl('9_3x3', 'Grid 3×3', [3, 3, 3]),
        rowTpl('9_4_5', '4 Atas 5 Bawah', [4, 5]),
        rowTpl('9_5_4', '5 Atas 4 Bawah', [5, 4]),
        rowTpl('9_1_4_4', '1 Atas 8 Bawah', [1, 4, 4], [1.4, 1.0, 1.0]),
        rowTpl('9_2_5_2', 'Tengah 5', [2, 5, 2]),
        rowTpl('9_2_3_2_2', '4 Baris', [2, 3, 2, 2]),
        rowTpl('9_3_3_3_c', 'Tengah Besar', [3, 3, 3], [1.0, 1.4, 1.0]),
      ];
    case 10:
      return [
        rowTpl('10_2x5', 'Grid 2×5', [5, 5]),
        rowTpl('10_5x2', 'Grid 5×2', [2, 2, 2, 2, 2]),
        rowTpl('10_3_4_3', 'Simetris 3 Baris', [3, 4, 3]),
        rowTpl('10_4_2_4', 'Tengah 2', [4, 2, 4]),
        rowTpl('10_3_2_2_3', 'Simetris 4 Baris', [3, 2, 2, 3]),
        rowTpl('10_1_3_3_3', '1 Atas 9 Bawah', [1, 3, 3, 3], [1.4, 1.0, 1.0, 1.0]),
      ];
    case 11:
      return [
        rowTpl('11_4_3_4', 'Simetris 3 Baris', [4, 3, 4]),
        rowTpl('11_3_5_3', 'Tengah 5', [3, 5, 3]),
        rowTpl('11_3_3_3_2', '4 Baris A', [3, 3, 3, 2]),
        rowTpl('11_2_3_3_3', '4 Baris B', [2, 3, 3, 3]),
        rowTpl('11_1_5_5', '1 Atas 10 Bawah', [1, 5, 5], [1.4, 1.0, 1.0]),
        rowTpl('11_3_4_4', '3 Baris A', [3, 4, 4]),
        rowTpl('11_4_4_3', '3 Baris B', [4, 4, 3]),
      ];
    case 12:
      return [
        rowTpl('12_3x4', 'Grid 3×4', [4, 4, 4]),
        rowTpl('12_4x3', 'Grid 4×3', [3, 3, 3, 3]),
        rowTpl('12_2x6', 'Grid 2×6', [6, 6]),
        rowTpl('12_6x2', 'Grid 6×2', [2, 2, 2, 2, 2, 2]),
        rowTpl('12_3_6_3', 'Tengah 6', [3, 6, 3]),
        rowTpl('12_1_4_4_3', '1 Atas 11 Bawah', [1, 4, 4, 3], [1.4, 1.0, 1.0, 1.0]),
      ];
    default: {
      // Dynamic symmetric layouts for 13..50 photos (matches Flutter app!)
      const sq = Math.round(Math.sqrt(count));
      const r1 = Math.max(2, Math.floor(count / sq));
      const r2 = Math.max(2, Math.ceil(count / sq));
      const list: WebGridTemplate[] = [
        rowTpl(`${count}_bal_${r1}`, `Grid ${r1} Baris`, splitBalanced(count, r1)),
      ];
      if (r2 !== r1) {
        list.push(
          rowTpl(`${count}_bal_${r2}`, `Grid ${r2} Baris`, splitBalanced(count, r2))
        );
      }
      const wideRows = Math.max(2, r1 - 1);
      if (wideRows !== r1 && wideRows !== r2) {
        list.push(
          rowTpl(
            `${count}_wide_${wideRows}`,
            `Lebar ${wideRows} Baris`,
            splitBalanced(count, wideRows)
          )
        );
      }
      const tallRows = Math.min(count, r2 + 1);
      if (tallRows !== r1 && tallRows !== r2) {
        list.push(
          rowTpl(
            `${count}_tall_${tallRows}`,
            `Tinggi ${tallRows} Baris`,
            splitBalanced(count, tallRows)
          )
        );
      }
      // 1 Hero on top + balanced rows below
      const rest = count - 1;
      const subRows = Math.max(2, Math.round(Math.sqrt(rest)));
      list.push(
        rowTpl(
          `${count}_hero`,
          `1 Atas ${rest} Bawah`,
          [1, ...splitBalanced(rest, subRows)],
          [1.5, ...Array.from({ length: subRows }, () => 1.0)]
        )
      );
      return list;
    }
  }
}
