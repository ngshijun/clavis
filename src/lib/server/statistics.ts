import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database } from '#lib/database.types.js';

type Supabase = SupabaseClient<Database>;

/** One figure as it stands among a classroom's students now, and among everyone on its subject. */
export interface Best {
	classroom: number | null;
	platform: number | null;
}

/**
 * What a student is told of the others on a classroom's subject: figures,
 * and never whose they are.
 */
export interface Records {
	/** The most stars any one student holds. */
	mostStars: Best;
	/** The fastest time on each stage, in seconds, by the stage's id. A stage nobody has one on is not in it. */
	fastest: Record<string, Best>;
}

/**
 * The records of a classroom's subject, for a student of that classroom. The
 * database answers nobody else, and counts as a fastest time only a timed
 * session that earned every star (P50a).
 */
export async function classroomRecords(supabase: Supabase, classroomId: string): Promise<Records> {
	const [stars, fastest] = await Promise.all([
		supabase.rpc('statistics_most_stars', { p_classroom_id: classroomId }),
		supabase.rpc('statistics_fastest', { p_classroom_id: classroomId })
	]);
	if (stars.error) throw stars.error;
	if (fastest.error) throw fastest.error;

	// A figure nobody has set yet is null, which the generated types do not know a function's column can be.
	const most: Partial<Best> = stars.data[0] ?? {};
	return {
		mostStars: { classroom: most.classroom ?? null, platform: most.platform ?? null },
		fastest: Object.fromEntries(
			fastest.data.map((row: { stage_id: string } & Best) => [
				row.stage_id,
				{ classroom: row.classroom, platform: row.platform }
			])
		)
	};
}
