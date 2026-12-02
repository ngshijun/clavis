import type { SupabaseClient } from '@supabase/supabase-js';
import * as z from 'zod';
import type { Database } from '#lib/database.types.js';
import { imagePaths } from '#lib/item-images.js';
import type { Stored } from '#lib/items/import.js';
import { getStage, type StageKind, type StageRows } from '#lib/server/practice.js';
import { inStageFolder } from '#lib/server/stage-pictures.js';

/**
 * What an import asks of a stage before it adds to it. An import into one
 * stage and the upload of a paper, which adds to the pools of its topics,
 * both read a stage this way.
 */

/** The fingerprint of each picture of a workbook that can be used, by the picture's name in the file. */
export const pictureMarksSchema = z.record(z.string().max(200), z.string().regex(/^[0-9a-f]{32}$/));

/** A stage as an import looks at it. */
export interface StoredStage extends Stored {
	/** The ids of the stage's questions, each beside its question. */
	ids: string[];
	/** The names of the learning points the stage's topic has, against which a row's new ones are told. */
	learningPoints: string[];
	/** The ids of what was read, by which the database knows the stage again. */
	seen: StageRows;
}

/**
 * What a stage holds now: the questions a row may repeat and the passages a
 * row's passage may already be. Null when the subject has no such stage.
 */
export async function readStored(
	supabase: SupabaseClient<Database>,
	subjectId: string,
	stageId: string,
	kind: StageKind
): Promise<StoredStage | null> {
	const stage = await getStage(supabase, subjectId, stageId, kind);
	if (!stage) return null;
	const passages = stage.entries.filter((entry) => entry.kind === 'passage');
	const questions = stage.entries.flatMap((entry) =>
		entry.kind === 'passage' ? entry.questions : [entry]
	);
	const ids = questions.map((each) => each.id);
	return {
		questions: questions.map((each) => each.payload),
		ids,
		seen: { passages: passages.map((each) => each.id), questions: ids },
		passages: passages.map(({ id, title, body, imagePath }) => ({
			id,
			title,
			body,
			image_path: imagePath
		})),
		learningPoints: stage.learningPoints.map((point) => point.name)
	};
}

/**
 * Whether a picture may become a new row's: it is in the stage's folder and
 * no row of the stage names it. A picture stored for an import is such a one
 * until the import is made.
 */
export function freePictures(stageId: string, stored: Stored): (path: string) => boolean {
	const taken = new Set(imagePaths(stored));
	return (path) => inStageFolder(stageId, path) && !taken.has(path);
}
