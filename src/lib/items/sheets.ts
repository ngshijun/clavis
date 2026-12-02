import { formattedFromMarkdown } from '#lib/formatted-markdown.js';
import { MAX_LEARNING_POINT_NAME_CHARS } from '#lib/learning-points.js';
import { m } from '#lib/paraglide/messages.js';
import { validatePassage } from '#lib/passage.js';
import {
	MAX_IMPORT_QUESTIONS,
	titleKey,
	type CandidatePassage,
	type CandidateQuestion,
	type Candidates,
	type ImportProblem
} from './import.js';
import { newId } from './kinds.js';
import { MAX_MARKS } from './limits.js';
import {
	DIFFICULTIES,
	TRUE_FALSE_WORDS,
	type ClozeMode,
	type Difficulty,
	type ItemType,
	type Marking,
	type NumericForm
} from './payload.js';
import { validateItem } from './schema.js';
import { clozeFromBrackets, sentenceToChips } from './text.js';

/**
 * The sheets of the import workbook: one a question type, and one of passages.
 * The template is written from these definitions and a filled workbook is read
 * by them, so the two cannot drift apart.
 *
 * Everything a teacher reads in the workbook (sheet names, headers, the words
 * a cell may hold, the notes) is in English whatever language the page is in:
 * a file is passed from one teacher to the next. What the review says about a
 * row is in the reader's language.
 */

/** A row's cells as text, by column key. A cell left empty, or whose column is gone, is ''. */
export type Cells = Record<string, string>;

/**
 * The pictures placed in a row's cells, by column key: each as a question
 * names a picture that is not stored yet. A cell with none has no key.
 */
export type Pictures = Record<string, string>;

export interface Column {
	key: string;
	/** The words in the header row, which is how the column is found when the file comes back. */
	header: string;
	/** In characters, in the template. */
	width: number;
	/** A column the sheet cannot be read without. */
	required?: boolean;
	/** A column whose cell holds a picture and no words. A picture in any other column is a mistake. */
	picture?: boolean;
	/** The words the cell holds one of. The template offers them as a list to pick from. */
	choices?: readonly string[];
	/** The cell holds the title of a passage, which the template offers a list of. */
	passages?: boolean;
	/** The cell holds the name of a topic, which the template offers a list of. */
	topics?: boolean;
}

export interface Sheet {
	/** The name on the sheet's tab. */
	name: string;
	columns: Column[];
	/**
	 * The examples from row 2 of the template on, each marked as one, so none
	 * is imported. A sheet with ways of answering that are written differently
	 * has one for each.
	 */
	samples: [Cells, ...Cells[]];
	/** What the Read me sheet says about filling this one. */
	notes: string[];
}

type Path = (string | number)[];

/** A row made into a question's own keys, and the column each key was read from. */
interface Built {
	own: Record<string, unknown>;
	/** The key of the column a payload path was read from, if it was read from one. */
	column: (path: Path) => string | undefined;
}

export interface QuestionSheet extends Sheet {
	/** Label a Picture has no sheet: its labels are put on the picture, which a sheet cannot do. */
	type: Exclude<ItemType, 'label_picture'>;
	build: (cells: Cells, pictures: Pictures) => Built;
	/**
	 * On a sheet of a paper's workbook, whose rows each name a Topic and their
	 * Marks: the pool of each topic of the paper's subject, by the topic's name
	 * as `titleKey` has it.
	 */
	pools?: Map<string, string>;
}

/** What is wrong with a row, and the header of the column it is wrong in, if it is one column's. */
export interface RowProblem {
	column: string | null;
	message: string;
}

/** A mistake found while a row is being read, before the question's own rules are asked. */
class Refusal extends Error {
	constructor(
		readonly column: string,
		message: string
	) {
		super(message);
	}
}

function refuse(column: string, message: string): never {
	throw new Refusal(column, message);
}

/** The things one cell holds, written with `|` between them. */
function list(cell: string): string[] {
	return cell
		.split('|')
		.map((each) => each.trim())
		.filter(Boolean);
}

/**
 * The names of learning points one cell holds, as they are stored: in small
 * letters, each once. `|` stands between them as in every list of the
 * template, and so does a comma, which is how a name is most often followed.
 */
function pointNames(cell: string): string[] {
	return [...new Set(cell.split(/[|,]/).map((each) => each.trim().toLowerCase()))].filter(Boolean);
}

/** A Yes or No cell. Left empty it is No. A cell Excel made a boolean arrives as TRUE or FALSE. */
function yesNo(cells: Cells, key: string): boolean {
	const written = (cells[key] ?? '').toLowerCase();
	if (['', 'no', 'n', 'false'].includes(written)) return false;
	if (['yes', 'y', 'true'].includes(written)) return true;
	return refuse(key, m.practice_import_yes_no());
}

const upTo = (count: number) => Array.from({ length: count }, (_, index) => index + 1);

// ---- The columns every question sheet has ----------------------------------

const QUESTION: Column = { key: 'question', header: 'Question', width: 48, required: true };

/** A column of cells that each hold a picture: a question's, a passage's, an option's, an item's. */
const picture = (key: string, header = 'Picture'): Column => ({
	key,
	header,
	width: Math.max(14, header.length + 2),
	picture: true
});

/** What a sheet asks with: the question, under the header given, and its picture. */
const asked = (question: Partial<Column> = {}): Column[] => [
	{ ...QUESTION, ...question },
	picture('picture')
];

/** A word as a cell shows it: `low` is Low. */
const titled = (word: string) => word[0].toUpperCase() + word.slice(1);

const YES_NO = ['Yes', 'No'];

const DIFFICULTY: Column = {
	key: 'difficulty',
	header: 'Difficulty',
	width: 12,
	choices: DIFFICULTIES.map(titled)
};
const TIP: Column = { key: 'tip', header: 'Tip', width: 32 };
const PASSAGE: Column = { key: 'passage', header: 'Passage', width: 28, passages: true };
/** The names of the learning points the question is filed under, of those its topic has. */
const LEARNING_POINTS: Column = { key: 'learning_points', header: 'Learning Points', width: 32 };

const FILING: Column[] = [DIFFICULTY, TIP, PASSAGE, LEARNING_POINTS];

/** The two columns every question sheet of a paper's workbook ends with. */
const TOPIC: Column = { key: 'topic', header: 'Topic', width: 28, required: true, topics: true };
const MARKS: Column = { key: 'marks', header: 'Marks', width: 8 };

/** The pool of the topic a Topic cell names. */
function poolOf(pools: Map<string, string>, cell: string): string {
	if (cell === '') refuse('topic', m.paper_upload_topic_required());
	return pools.get(titleKey(cell)) ?? refuse('topic', m.paper_upload_topic_unknown({ name: cell }));
}

/** What a question is worth, as its Marks cell has it. Left empty, it is 1. */
function marksOf(cell: string): number {
	if (cell === '') return 1;
	const marks = Number(cell);
	if (!Number.isInteger(marks) || marks < 1 || marks > MAX_MARKS) {
		refuse('marks', m.paper_upload_marks({ max: MAX_MARKS }));
	}
	return marks;
}

/** Left empty, a question is of medium difficulty. */
const DIFFICULTY_WORDS = new Map<string, Difficulty>([
	['', 'medium'],
	...DIFFICULTIES.map((each): [string, Difficulty] => [each, each])
]);

// ---- Multiple Choice, Multiple Response ------------------------------------

const LETTERS = ['A', 'B', 'C', 'D', 'E', 'F'];

/** An option's own columns: its words, its picture, and the tip for a pupil who picks it wrongly. */
const optionKeys = (letter: string) => ({
	text: `option_${letter}`,
	picture: `picture_${letter}`,
	tip: `tip_${letter}`
});

const choiceColumns = (answer: Column): Column[] => [
	...asked(),
	...LETTERS.flatMap((letter) => {
		const keys = optionKeys(letter);
		return [
			{ key: keys.text, header: `Option ${letter}`, width: 20 },
			picture(keys.picture, `Option ${letter} Picture`),
			{ key: keys.tip, header: `Option ${letter} Tip`, width: 28 }
		];
	}),
	answer,
	// These two types have no tip of their own: theirs are on their wrong options.
	DIFFICULTY,
	PASSAGE,
	LEARNING_POINTS
];

const choice =
	(type: 'mcq' | 'mrq') =>
	(cells: Cells, pictures: Pictures): Built => {
		// An option keeps the letter of its columns, so empty ones in between change no answer.
		const filled = LETTERS.filter((letter) => {
			const keys = optionKeys(letter);
			return cells[keys.text] || pictures[keys.picture] || cells[keys.tip];
		});
		const picked = cells.answer
			.toUpperCase()
			.split(/[\s,;|/&]+/)
			.filter(Boolean);
		const wrong =
			type === 'mcq' ? m.practice_import_answer_letter() : m.practice_import_answer_letters();
		if (picked.some((letter) => !filled.includes(letter))) refuse('answer', wrong);
		if (type === 'mcq' && picked.length > 1) refuse('answer', wrong);
		// Said rather than dropped: a tip written for a right option would never be shown.
		const tipped = picked.find((letter) => cells[optionKeys(letter).tip]);
		if (tipped) refuse(optionKeys(tipped).tip, m.practice_import_tip_on_answer());

		return {
			own: {
				options: filled.map((letter) => {
					const keys = optionKeys(letter);
					return {
						text: cells[keys.text],
						image_path: pictures[keys.picture],
						is_correct: picked.includes(letter),
						tip: formattedFromMarkdown(cells[keys.tip] ?? '')
					};
				})
			},
			column: ([key, index, inner]) => {
				if (key !== 'options') return undefined;
				// About the list as a whole: too few options is no one column's, the rest is the answer's.
				if (typeof index !== 'number') return filled.length < 2 ? undefined : 'answer';
				const keys = optionKeys(filled[index]);
				if (inner === 'tip') return keys.tip;
				return inner === 'image_path' ? keys.picture : keys.text;
			}
		};
	};

// ---- True or False ---------------------------------------------------------

function trueFalse(cells: Cells): Built {
	const written = cells.answer.toLowerCase();
	const words = TRUE_FALSE_WORDS.find((pair) =>
		pair.some((word) => word.toLowerCase() === written)
	);
	if (!words) return refuse('answer', m.practice_import_true_false());
	return {
		own: {
			answer: words[0].toLowerCase() === written,
			// True and False are the runner's own words, which follow the reader's language. Any
			// other pair is the language of the question, so pupils choose between those words.
			labels: words === TRUE_FALSE_WORDS[0] ? undefined : [...words]
		},
		column: () => 'answer'
	};
}

// ---- Tick Table ------------------------------------------------------------

const TICK_ROWS = upTo(8);

function tickTable(cells: Cells): Built {
	const groups = list(cells.columns).map((text) => ({ id: newId(), text }));
	const used = TICK_ROWS.filter((n) => cells[`row_${n}`] || cells[`tick_${n}`]);
	const items = used.map((n) => {
		const tick = cells[`tick_${n}`];
		const group = groups.find((each) => each.text.toLowerCase() === tick.toLowerCase());
		if (tick && !group) refuse(`tick_${n}`, m.practice_import_not_a_column({ value: tick }));
		return { id: newId(), text: cells[`row_${n}`], group_id: group?.id ?? '' };
	});
	return {
		own: { groups, items },
		column: ([key, index, inner]) => {
			if (key === 'groups') return 'columns';
			if (key !== 'items') return undefined;
			if (typeof index !== 'number') return 'row_1';
			return `${inner === 'group_id' ? 'tick' : 'row'}_${used[index]}`;
		}
	};
}

// ---- Pick Words ------------------------------------------------------------

/** A sentence cut at its spaces, with the words written in [square brackets] marked as answers. */
function markedWords(sentence: string): { text: string; is_correct: boolean }[] {
	const words: { text: string; is_correct: boolean }[] = [];
	let text = '';
	let marked = false;
	let inside = false;
	const close = () => {
		if (text) words.push({ text, is_correct: marked });
		text = '';
		marked = false;
	};
	for (const character of sentence) {
		if (character === '[') inside = true;
		else if (character === ']') inside = false;
		else if (/\s/.test(character)) close();
		else {
			text += character;
			// Punctuation stays on its word, so a word is an answer if any of it is in brackets.
			marked ||= inside;
		}
	}
	close();
	return words;
}

function pickWords(cells: Cells): Built {
	const options = markedWords(cells.sentence);
	if (options.length > 0 && !options.some((word) => word.is_correct)) {
		refuse('sentence', m.practice_import_pick_words_brackets());
	}
	return { own: { options }, column: () => 'sentence' };
}

// ---- Fill in the Blanks ----------------------------------------------------

/** The answer modes by the names the builder gives them. Left empty, it is typing. */
const CLOZE_MODES: [string, ClozeMode][] = [
	['Typing', 'typing'],
	['Word Bank', 'bank'],
	['Choices', 'choices']
];
const CLOZE_MODE_WORDS = new Map<string, ClozeMode>([
	['', 'typing'],
	...CLOZE_MODES.map(([name, mode]): [string, ClozeMode] => [name.toLowerCase(), mode])
]);

function cloze(cells: Cells): Built {
	const mode = CLOZE_MODE_WORDS.get(cells.mode.toLowerCase());
	if (!mode) return refuse('mode', m.practice_import_cloze_mode());
	if (mode !== 'bank' && cells.extra) {
		refuse(
			'extra',
			mode === 'choices' ? m.practice_import_cloze_extra_choices() : m.practice_import_cloze_extra()
		);
	}

	const { text, blanks } = clozeFromBrackets(cells.text);
	// Said in the file's own terms: a blank written as for Typing has no wrong choices to pick from.
	const alone =
		mode === 'choices' ? blanks.find((blank) => blank.accepted.length === 1) : undefined;
	if (alone) refuse('text', m.practice_import_cloze_choices_missing({ n: alone.index }));
	const answers = blanks.map((blank) => blank.accepted[0]).filter(Boolean);
	return {
		own: {
			text,
			// For a choice at each blank the first word written is the answer and all are the choices.
			blanks:
				mode === 'choices'
					? blanks.map((blank) => ({
							index: blank.index,
							accepted: blank.accepted.slice(0, 1),
							choices: blank.accepted
						}))
					: blanks,
			mode: mode === 'typing' ? undefined : mode,
			...(mode === 'bank'
				? {
						distractors: list(cells.extra),
						// The bank holds each answer once, so an answer two blanks share has to be reusable.
						reuse: new Set(answers).size < answers.length ? true : undefined
					}
				: {})
		},
		column: ([key]) => (key === 'distractors' ? 'extra' : 'text')
	};
}

// ---- Short Answer, Word Completion -----------------------------------------

/** Who marks it, by the names the builder gives them. Left empty, it is marked against its answers. */
const MARKINGS: [string, Marking][] = [
	['Automatically', 'key'],
	['By the Teacher', 'teacher']
];
const MARKING_WORDS = new Map<string, Marking>([
	['', 'key'],
	...MARKINGS.map(([name, marking]): [string, Marking] => [name.toLowerCase(), marking])
]);

function shortAnswer(cells: Cells): Built {
	const marking = MARKING_WORDS.get(cells.marked.toLowerCase());
	if (!marking) return refuse('marked', m.practice_import_marked());
	// A question holds what it is marked against in one way, and nothing of the other.
	if (marking === 'teacher') {
		if (cells.answers) refuse('answers', m.practice_import_answers_unused());
		return { own: { marking, model_answer: cells.model }, column: () => 'model' };
	}
	if (cells.model) refuse('model', m.practice_import_model_unused());
	return { own: { accepted_answers: list(cells.answers) }, column: () => 'answers' };
}

function wordCompletion(cells: Cells): Built {
	return {
		own: { answer: cells.word, reveal_first: yesNo(cells, 'reveal') || undefined },
		column: () => 'word'
	};
}

// ---- Number ----------------------------------------------------------------

/** The answer forms by the names the builder gives them, and by a short name for the long ones. */
const FORM_WORDS = new Map<string, NumericForm>([
	['', 'number'],
	['number', 'number'],
	['fraction', 'fraction'],
	['mixed number', 'mixed'],
	['mixed', 'mixed'],
	['ratio', 'ratio'],
	['money', 'money'],
	['time', 'time'],
	['measure in two units', 'measure'],
	['measure', 'measure']
]);

const FORM_NAMES: Record<NumericForm, string> = {
	number: 'Number',
	fraction: 'Fraction',
	mixed: 'Mixed Number',
	ratio: 'Ratio',
	money: 'Money',
	time: 'Time',
	measure: 'Measure'
};

/** The columns beside the answer that each form reads. One filled in for another form is a mistake. */
const FORM_COLUMNS: Record<NumericForm, string[]> = {
	number: ['unit', 'tolerance'],
	fraction: ['equal'],
	mixed: ['unit', 'equal'],
	ratio: ['equal'],
	money: [],
	time: [],
	measure: []
};

/** A number as a person writes it: 1,500 and 1 500 are both 1500. NaN for anything else. */
function toNumber(written: string): number {
	const digits = written.replace(/[\s,]/g, '');
	return digits === '' ? NaN : Number(digits);
}

/** The answer cell, read in its form. */
function numericAnswer(form: NumericForm, written: string): Record<string, unknown> {
	const value = written;
	switch (form) {
		case 'number':
		case 'money': {
			const answer = toNumber(form === 'money' ? written.replace(/^rm\s*/i, '') : written);
			if (Number.isNaN(answer)) refuse('answer', m.practice_import_not_number({ value }));
			return { answer };
		}
		case 'fraction': {
			const found = /^(\d+)\s*\/\s*(\d+)$/.exec(written);
			if (!found) return refuse('answer', m.practice_import_not_fraction({ value }));
			return { parts: [Number(found[1]), Number(found[2])] };
		}
		case 'mixed': {
			const found = /^(\d+)\s+(\d+)\s*\/\s*(\d+)$/.exec(written);
			if (!found) return refuse('answer', m.practice_import_not_mixed({ value }));
			return { parts: [Number(found[1]), Number(found[2]), Number(found[3])] };
		}
		case 'ratio': {
			if (!/^\d+(\s*:\s*\d+){1,2}$/.test(written)) {
				refuse('answer', m.practice_import_not_ratio({ value }));
			}
			return { parts: written.split(':').map((term) => Number(term.trim())) };
		}
		case 'time': {
			// 5.50 p.m., 5:50 pm and 17:50 are all times; with no a.m. or p.m. it is the 24-hour clock.
			const found = /^(\d{1,2})\s*[:.]\s*(\d{2})\s*(a\.?\s?m\.?|p\.?\s?m\.?)?$/i.exec(written);
			if (!found) return refuse('answer', m.practice_import_not_time({ value }));
			const period = found[3] ? (found[3][0].toLowerCase() === 'a' ? 'am' : 'pm') : null;
			return { parts: [Number(found[1]), Number(found[2])], period };
		}
		case 'measure': {
			const found = /^(\d+)\s*([^\d\s]+)\s+(\d+)\s*([^\d\s]+)$/.exec(written);
			if (!found) return refuse('answer', m.practice_import_not_measure({ value }));
			return { parts: [Number(found[1]), Number(found[3])], units: [found[2], found[4]] };
		}
	}
}

function numeric(cells: Cells): Built {
	const form = FORM_WORDS.get(cells.form.toLowerCase());
	if (!form) return refuse('form', m.practice_import_numeric_form());
	if (!cells.answer) refuse('answer', m.practice_import_cell_empty());

	const equal = yesNo(cells, 'equal');
	const filled = { unit: cells.unit !== '', tolerance: cells.tolerance !== '', equal };
	for (const key of ['unit', 'tolerance', 'equal'] as const) {
		if (filled[key] && !FORM_COLUMNS[form].includes(key)) {
			refuse(key, m.practice_import_numeric_unused({ form: FORM_NAMES[form] }));
		}
	}

	const tolerance = cells.tolerance === '' ? undefined : toNumber(cells.tolerance);
	if (Number.isNaN(tolerance)) {
		refuse('tolerance', m.practice_import_not_number({ value: cells.tolerance }));
	}

	return {
		own: {
			form,
			...numericAnswer(form, cells.answer),
			unit: cells.unit,
			tolerance,
			// One column for the three allowances, since each form has at most one of them.
			...(form === 'mixed' ? { improper: equal || undefined } : { equivalent: equal || undefined })
		},
		column: ([key]) => (key === 'unit' || key === 'tolerance' ? key : 'answer')
	};
}

// ---- Matching --------------------------------------------------------------

/** What an item or an answer shows a pupil: its words, its picture, or both. */
type Shown = { text: string; image_path?: string };

const holds = (entry: Shown) => entry.text !== '' || entry.image_path !== undefined;

const PAIRS = upTo(8);

function matching(cells: Cells, pictures: Pictures): Built {
	const shown = (side: 'left' | 'right', n: number): Shown => ({
		text: cells[`${side}_${n}`],
		image_path: pictures[`${side}_picture_${n}`]
	});
	const used = PAIRS.filter((n) => holds(shown('left', n)) || holds(shown('right', n)));
	const left = used.map((n) => ({ id: newId(), ...shown('left', n) }));

	// One answer serves two items by being paired twice, so what shows the same is one answer.
	const right: ({ id: string } & Shown)[] = [];
	const answer = (entry: Shown) => {
		const known = right.find(
			(each) => each.text === entry.text && each.image_path === entry.image_path
		);
		if (known) return known;
		right.push({ id: newId(), ...entry });
		return right[right.length - 1];
	};
	const pairs = used.flatMap((n, index) => {
		const entry = shown('right', n);
		return holds(entry) ? [{ left_id: left[index].id, right_id: answer(entry).id }] : [];
	});
	list(cells.extras).forEach((text) => answer({ text }));

	return {
		own: { left, right, pairs },
		column: ([key, index, inner]) => {
			if (key !== 'left' || typeof index !== 'number') return undefined;
			// An item with no words is the item's own column; one with no pair is its answer's.
			return `${inner === 'text' ? 'left' : 'right'}_${used[index]}`;
		}
	};
}

// ---- Ordering, Sentence Rearrangement --------------------------------------

const ORDER_ITEMS = upTo(8);

function ordering(cells: Cells, pictures: Pictures): Built {
	const used = ORDER_ITEMS.filter((n) => cells[`item_${n}`] || pictures[`item_picture_${n}`]);
	const items = used.map((n) => ({
		id: newId(),
		text: cells[`item_${n}`],
		image_path: pictures[`item_picture_${n}`]
	}));
	return {
		own: { items, correct_order: items.map((item) => item.id) },
		column: ([key, index]) =>
			key === 'items' && typeof index === 'number' ? `item_${used[index]}` : undefined
	};
}

function rearrange(cells: Cells): Built {
	const items = sentenceToChips(cells.sentence).map((text) => ({ id: newId(), text }));
	return {
		own: { items, correct_order: items.map((item) => item.id) },
		column: () => 'sentence'
	};
}

// ---- Classify --------------------------------------------------------------

const GROUPS = upTo(4);

function classify(cells: Cells): Built {
	const used = GROUPS.filter((n) => cells[`group_${n}`] || cells[`items_${n}`]);
	const groups = used.map((n) => ({ id: newId(), text: cells[`group_${n}`] }));
	const items = used.flatMap((n, index) =>
		list(cells[`items_${n}`]).map((text) => ({ id: newId(), text, group_id: groups[index].id, n }))
	);
	return {
		own: { groups, items: items.map(({ id, text, group_id }) => ({ id, text, group_id })) },
		column: ([key, index]) => {
			if (typeof index !== 'number') return undefined;
			if (key === 'groups') return `group_${used[index]}`;
			return key === 'items' ? `items_${items[index].n}` : undefined;
		}
	};
}

// ---- The sheets ------------------------------------------------------------

const PIPE = 'with | between them';
const TIPS =
	'An option’s Tip is shown to a pupil who picks that option wrongly. A right option takes no tip.';
const CHINESE = 'In a Chinese sentence, put a space between the words.';

/** The question sheets, in the order the builder lists the types. */
export const QUESTION_SHEETS: QuestionSheet[] = [
	{
		type: 'mcq',
		name: 'Multiple Choice',
		columns: choiceColumns({
			key: 'answer',
			header: 'Answer',
			width: 10,
			required: true,
			choices: LETTERS
		}),
		samples: [
			{
				question: 'Which part of a plant takes in water?',
				option_A: 'Roots',
				option_B: 'Stem',
				tip_B: 'The stem carries water up the plant.',
				option_C: 'Leaf',
				tip_C: 'A leaf makes food from sunlight.',
				option_D: 'Flower',
				answer: 'A',
				difficulty: 'Low'
			}
		],
		notes: ['Fill in two to six options. Answer is the letter of the right one.', TIPS],
		build: choice('mcq')
	},
	{
		type: 'mrq',
		name: 'Multiple Response',
		columns: choiceColumns({ key: 'answer', header: 'Answers', width: 12, required: true }),
		samples: [
			{
				question: 'Which of these are parts of a plant?',
				option_A: 'Roots',
				option_B: 'Wheel',
				tip_B: 'A wheel is part of a car.',
				option_C: 'Leaf',
				option_D: 'Stem',
				answer: 'A, C, D',
				difficulty: 'Medium'
			}
		],
		notes: ['Answers holds the letters of all the right options, two or more: A, C.', TIPS],
		build: choice('mrq')
	},
	{
		type: 'true_false',
		name: 'True or False',
		columns: [
			...asked({ header: 'Statement' }),
			{
				key: 'answer',
				header: 'Answer',
				width: 12,
				required: true,
				choices: TRUE_FALSE_WORDS.flat()
			},
			...FILING
		],
		samples: [{ question: 'A plant makes its own food.', answer: 'True' }],
		notes: [
			'Answer is True or False.',
			'Pick a word of another pair, such as Betul or Salah, and pupils choose between those two words.'
		],
		build: trueFalse
	},
	{
		type: 'tick_table',
		name: 'Tick Table',
		columns: [
			...asked(),
			{ key: 'columns', header: 'Columns', width: 24, required: true },
			...TICK_ROWS.flatMap((n) => [
				{ key: `row_${n}`, header: `Row ${n}`, width: 20 },
				{ key: `tick_${n}`, header: `Tick ${n}`, width: 14 }
			]),
			...FILING
		],
		samples: [
			{
				question: 'Tick the right column for each one.',
				columns: 'Living | Non-living',
				row_1: 'Cat',
				tick_1: 'Living',
				row_2: 'Rock',
				tick_2: 'Non-living',
				row_3: 'Tree',
				tick_3: 'Living'
			}
		],
		notes: [
			`Columns holds the names of the two to five columns pupils tick under, ${PIPE}.`,
			'Each Row is one line of the table. The Tick beside it names the column that is right for it.'
		],
		build: tickTable
	},
	{
		type: 'pick_words',
		name: 'Pick Words',
		columns: [
			...asked(),
			{ key: 'sentence', header: 'Sentence', width: 48, required: true },
			...FILING
		],
		samples: [
			{
				question: 'Pick the nouns in this sentence.',
				sentence: 'The [cat] sat on the [mat].'
			}
		],
		notes: [
			'Write the sentence whole, with [square brackets] around each word that is an answer.',
			CHINESE
		],
		build: pickWords
	},
	{
		type: 'cloze',
		name: 'Fill in the Blanks',
		columns: [
			...asked({ required: false }),
			{ key: 'text', header: 'Text', width: 56, required: true },
			{
				key: 'mode',
				header: 'Answer Mode',
				width: 14,
				choices: CLOZE_MODES.map(([name]) => name)
			},
			{ key: 'extra', header: 'Extra Words', width: 20 },
			...FILING
		],
		// One a way of answering, since each is written its own way.
		samples: [
			{
				question: 'Fill in the blanks.',
				text: 'The [roots] take in water and the [leaves] make food.',
				mode: 'Word Bank',
				extra: 'stem | flower'
			},
			{
				question: 'Choose the right word.',
				text: 'Plants take in water through their [roots|stem|flower].',
				mode: 'Choices'
			},
			{
				question: 'Type the missing word.',
				text: 'Rain falls from grey [clouds|cloud].',
				mode: 'Typing'
			}
		],
		notes: [
			'Write the text whole, with the answer to each blank in [square brackets].',
			'Answer Mode is Typing, Word Bank or Choices. Left empty, it is Typing. The yellow rows show one of each.',
			'Typing: pupils type each answer. To accept more than one spelling, put | between them: [colour|color].',
			`Word Bank: pupils pick from the answers and the Extra Words. Write the Extra Words ${PIPE}.`,
			'Choices: pupils pick from a short list at each blank. In each bracket write the answer first, then the wrong choices, with | between: [roots|stem|flower]. Two to four in all. The Extra Words column is not used.',
			'Question is optional on this sheet: a line above the text.'
		],
		build: cloze
	},
	{
		type: 'short_answer',
		name: 'Short Answer',
		columns: [
			...asked(),
			{ key: 'answers', header: 'Accepted Answers', width: 32, required: true },
			{
				key: 'marked',
				header: 'Marked',
				width: 16,
				choices: MARKINGS.map(([name]) => name)
			},
			{ key: 'model', header: 'Model Answer', width: 40 },
			...FILING
		],
		samples: [
			{
				question: 'Which gas do plants take in from the air?',
				answers: 'carbon dioxide | CO2',
				marked: 'Automatically'
			},
			{
				question: 'Explain why a wet shirt dries faster on a windy day.',
				marked: 'By the Teacher',
				model:
					'Moving air carries water vapour away from the shirt, so the water evaporates faster.'
			}
		],
		notes: [
			'Marked is Automatically or By the Teacher. Left empty, it is Automatically. The yellow rows show one of each.',
			`Automatically: Accepted Answers holds every answer you accept, ${PIPE}. The Model Answer column is not used.`,
			'By the Teacher: pupils write their answer out and a teacher of their classroom marks it. Model Answer holds what the teacher marks against. The Accepted Answers column is not used.'
		],
		build: shortAnswer
	},
	{
		type: 'word_completion',
		name: 'Word Completion',
		columns: [
			...asked({ header: 'Clue' }),
			{ key: 'word', header: 'Word', width: 20, required: true },
			{ key: 'reveal', header: 'Show First Letter', width: 18, choices: YES_NO },
			...FILING
		],
		samples: [
			{
				question: 'The green part of a plant that makes food.',
				word: 'leaf',
				reveal: 'Yes'
			}
		],
		notes: [
			'Word is one word with no spaces. Pupils get one box for each letter.',
			'Show First Letter left empty is No.'
		],
		build: wordCompletion
	},
	{
		type: 'numeric',
		name: 'Number',
		columns: [
			...asked(),
			{ key: 'form', header: 'Answer Form', width: 16, choices: Object.values(FORM_NAMES) },
			{ key: 'answer', header: 'Answer', width: 16, required: true },
			{ key: 'unit', header: 'Unit', width: 10 },
			{ key: 'tolerance', header: 'Tolerance', width: 12 },
			{ key: 'equal', header: 'Accept Equal Answers', width: 22, choices: YES_NO },
			...FILING
		],
		samples: [
			{
				question: 'What fraction of the pizza is left?',
				form: 'Fraction',
				answer: '3/4',
				equal: 'Yes'
			}
		],
		notes: [
			'Pick the Answer Form and write the answer in it. Left empty, it is Number.',
			'Number: 12.5. Fraction: 3/4. Mixed Number: 2 1/2. Ratio: 3:4. Money: 19.20. Time: 7:30 am, or 19:30. Measure: 2 kg 500 g.',
			'Unit goes with Number and Mixed Number, such as cm.',
			'Tolerance goes with Number: with 0.1, an answer within 0.1 of yours is right.',
			'Accept Equal Answers also takes 2/4 for 1/2, 2:4 for 1:2, and 5/2 for 2 1/2.'
		],
		build: numeric
	},
	{
		type: 'matching',
		name: 'Matching',
		columns: [
			...asked(),
			...PAIRS.flatMap((n) => [
				{ key: `left_${n}`, header: `Item ${n}`, width: 18 },
				picture(`left_picture_${n}`, `Item ${n} Picture`),
				{ key: `right_${n}`, header: `Answer ${n}`, width: 18 },
				picture(`right_picture_${n}`, `Answer ${n} Picture`)
			]),
			{ key: 'extras', header: 'Extra Answers', width: 20 },
			...FILING
		],
		samples: [
			{
				question: 'Match each animal to its young.',
				left_1: 'Cat',
				right_1: 'Kitten',
				left_2: 'Dog',
				right_2: 'Puppy',
				left_3: 'Cow',
				right_3: 'Calf',
				extras: 'Chick'
			}
		],
		notes: [
			'Each Item and the Answer beside it are one right pair.',
			'An item or an answer is words, a picture, or both.',
			'To let one answer serve two items, write it the same both times.',
			`Extra Answers have no partner. Write them ${PIPE}.`
		],
		build: matching
	},
	{
		type: 'ordering',
		name: 'Ordering',
		columns: [
			...asked(),
			...ORDER_ITEMS.flatMap((n) => [
				{ key: `item_${n}`, header: `Item ${n}`, width: 18 },
				picture(`item_picture_${n}`, `Item ${n} Picture`)
			]),
			...FILING
		],
		samples: [
			{
				question: 'Put the stages of a butterfly’s life in order.',
				item_1: 'Egg',
				item_2: 'Caterpillar',
				item_3: 'Pupa',
				item_4: 'Butterfly'
			}
		],
		notes: [
			'Write the items in their right order. Pupils get them shuffled.',
			'An item is words, a picture, or both.'
		],
		build: ordering
	},
	{
		type: 'rearrange',
		name: 'Sentence Rearrangement',
		columns: [
			...asked(),
			{ key: 'sentence', header: 'Sentence', width: 48, required: true },
			...FILING
		],
		samples: [
			{
				question: 'Put the words in order to make a sentence.',
				sentence: 'The cat sat on the mat.'
			}
		],
		notes: ['Write the sentence in its right order. Pupils get its words shuffled.', CHINESE],
		build: rearrange
	},
	{
		type: 'classify',
		name: 'Classify',
		columns: [
			...asked(),
			...GROUPS.flatMap((n) => [
				{ key: `group_${n}`, header: `Group ${n}`, width: 18 },
				{ key: `items_${n}`, header: `Group ${n} Items`, width: 28 }
			]),
			...FILING
		],
		samples: [
			{
				question: 'Sort these into living and non-living things.',
				group_1: 'Living things',
				items_1: 'Cat | Tree | Bird',
				group_2: 'Non-living things',
				items_2: 'Rock | Chair'
			}
		],
		notes: [`Name two to four groups, and write the items of each beside it, ${PIPE}.`],
		build: classify
	}
];

/**
 * The passages of a workbook. A question joins one by its title, which the
 * question's Passage cell holds, so a passage has no other name to keep.
 */
export const PASSAGE_SHEET: Sheet = {
	name: 'Passages',
	columns: [
		{ key: 'title', header: 'Title', width: 32, required: true },
		picture('picture'),
		{ key: 'text', header: 'Text', width: 90 }
	],
	samples: [
		{
			title: 'The Water Cycle',
			text: 'The sun heats the sea, and water rises into the air as vapour. High up it cools and forms clouds. Rain falls from the clouds and runs back to the sea.'
		}
	],
	notes: [
		'A passage is a title with a text, a picture, or both.',
		'For a new paragraph in the Text cell, press Alt+Enter, or Option+Return on a Mac.'
	]
};

/** Every sheet that is read, in the order the template has them. */
export const SHEETS: Sheet[] = [...QUESTION_SHEETS, PASSAGE_SHEET];

/**
 * How the first cell of an example row begins. A row that begins so is never
 * imported, whatever else was typed into it, so the mark a teacher reads is
 * the whole of the rule.
 */
export const EXAMPLE_MARK = 'Example:';

/** The examples of a sheet as the template writes them: its samples, each marked as one. */
export function exampleRows(sheet: Sheet): Cells[] {
	const [first] = sheet.columns;
	return sheet.samples.map((sample) => ({
		...sample,
		[first.key]: `${EXAMPLE_MARK} ${sample[first.key]}`
	}));
}

/** The name of the template's first sheet, which only explains the others and is never read. */
export const README_NAME = 'Read me';
/** The name of the sheet of a paper's template that lists the subject's topics, for a Topic cell to pick from. */
export const TOPICS_NAME = 'Topics';

/**
 * What a Read me sheet says: a title, then short parts a teacher can find
 * her way in, the last of them one for each sheet.
 */
export interface ReadMe {
	title: string;
	parts: { heading: string; lines: string[] }[];
}

/** The Read me of a workbook of `sheets`: a stage's import, or a paper's upload. */
function readMe(sheets: Sheet[], paper: boolean): ReadMe {
	return {
		title: paper ? 'Uploading a paper to Clavis' : 'Importing practice questions into Clavis',
		parts: [
			{
				heading: 'How it works',
				lines: [
					'1. Open the sheet for the type of question you want. Leave the other sheets as they are.',
					'2. Type one question in each row, under the yellow example.',
					paper
						? '3. Save the file, then open the paper in Clavis and choose the file under Upload.'
						: '3. Save the file, then choose it under Import in Clavis.',
					'4. Clavis shows what the file adds and which rows to fix. Nothing is added until you confirm.'
				]
			},
			{
				heading: 'Good to know',
				lines: [
					`A yellow row that begins with “${EXAMPLE_MARK}” shows how a row is filled in. It is never imported. A sheet whose rows are written in more than one way has one for each.`,
					'Keep the header row as it is. A file whose columns were renamed, added or removed is not taken.',
					'A cell that shows a small arrow has a list. Pick from it.',
					'Difficulty left empty is Medium. Tip, Passage and Learning Points are optional.',
					...(paper
						? [
								`Topic is where the question is filed in the subject’s pool. Pick it from the list; the ${TOPICS_NAME} sheet has them all.`,
								`Marks is what the question is worth, from 1 to ${MAX_MARKS}. Left empty it is 1.`,
								'The questions join the paper in the order of the sheets, then of the rows. Put them in order on the paper in Clavis.'
							]
						: []),
					`Learning Points takes names with | or a comma between them: Counting | Place value. A name the ${paper ? 'question' : 'stage'}’s topic does not have yet is shown to you as a new learning point before anything is added.`,
					'A tip is shown in the result to a pupil who gets the question wrong.',
					'Start from this template: its cells keep 3/4 and 7:30 as you type them.',
					paper
						? 'A question the pool already has is not added a second time: the paper takes the pool’s, with the marks it has there.'
						: 'A question the stage already has is left out, so importing a file twice adds nothing twice.',
					`One file holds up to ${MAX_IMPORT_QUESTIONS} questions.`,
					'Label a Picture has no sheet. It is made in Clavis.'
				]
			},
			{
				heading: 'Formatting',
				lines: [
					'The question, the tips and a passage’s Text can be formatted with these marks:',
					'**bold**    *italic*    ++underline++    ~~strikethrough~~',
					'A line that starts with “- ” is a bulleted list item, and one that starts with “1. ” a numbered one.',
					'Put \\ before a mark to keep it as it is: 2\\*3 stays 2*3.'
				]
			},
			{
				heading: 'Pictures',
				lines: [
					'A picture goes in a Picture column, in the row of its question.',
					'In Excel: select the cell, then Insert, Pictures, Place in Cell.',
					'A Picture cell holds the picture only. The words go in the column before it.',
					'PNG, JPEG, WebP and GIF pictures can be used.'
				]
			},
			{
				heading: 'Questions that share a passage',
				lines: [
					`1. Write the passage once on the ${PASSAGE_SHEET.name} sheet.`,
					'2. In the Passage column of each of its questions, pick its title from the list.',
					'The questions of one passage may be on different sheets. They follow the passage in the order of the sheets, then of the rows.',
					...(paper ? ['The questions of one passage have one Topic.'] : [])
				]
			},
			...sheets.map((sheet) => ({ heading: sheet.name, lines: sheet.notes }))
		]
	};
}

/**
 * A workbook as its template is written and as it is read back: its sheets,
 * its Read me, and the names a Topic cell is picked from.
 */
export interface Workbook {
	sheets: Sheet[];
	readMe: ReadMe;
	topics: string[];
}

/** The workbook that is imported into one stage. */
export const STAGE_WORKBOOK: Workbook = {
	sheets: SHEETS,
	readMe: readMe(SHEETS, false),
	topics: []
};

/**
 * The workbook that is uploaded as a paper of a subject with these topics:
 * the stage's, with a Topic and Marks on every question.
 */
export function paperWorkbook(topics: { name: string; poolId: string }[]): Workbook {
	// Of two topics with one name, the first is the one the name means.
	const pools = new Map(topics.toReversed().map((topic) => [titleKey(topic.name), topic.poolId]));
	const filed = { topic: topics[0]?.name ?? '', marks: '1' };
	const sheets: Sheet[] = [
		...QUESTION_SHEETS.map((sheet): QuestionSheet => ({
			...sheet,
			columns: [...sheet.columns, TOPIC, MARKS],
			samples: [
				{ ...sheet.samples[0], ...filed },
				...sheet.samples.slice(1).map((sample) => ({ ...sample, ...filed }))
			],
			pools
		})),
		PASSAGE_SHEET
	];
	return { sheets, readMe: readMe(sheets, true), topics: topics.map((topic) => topic.name) };
}

// ---- Reading rows ----------------------------------------------------------

const headerOf = (sheet: Sheet, key: string | undefined) =>
	sheet.columns.find((column) => column.key === key)?.header ?? null;

/** The cells of a row with every column of its sheet there, so no reader meets `undefined`. */
function whole(sheet: Sheet, cells: Cells): Cells {
	return Object.fromEntries(sheet.columns.map((column) => [column.key, cells[column.key] ?? '']));
}

/**
 * One row of a question sheet as a complete question, or what is wrong with
 * it. The question is checked by the same rules as one saved in the builder;
 * the first thing wrong is what the row says, beside the column it was read
 * from.
 *
 * A row names its learning points by their names, in any capitals. A name
 * the stage's topic does not have yet is not a mistake of the row: the
 * review shows it as a new learning point, for a typo to be caught there.
 *
 * A row of a paper's workbook also names its topic, which must be one of the
 * subject's, and may say what it is worth.
 */
export function readQuestionRow(
	sheet: QuestionSheet,
	written: Cells,
	pictures: Pictures = {}
): { ok: true; question: CandidateQuestion } | { ok: false; problem: RowProblem } {
	const cells = whole(sheet, written);
	try {
		const worded = sheet.columns.find((column) => column.picture && cells[column.key]);
		if (worded) refuse(worded.key, m.practice_import_picture_words());
		const difficulty = DIFFICULTY_WORDS.get(cells.difficulty.toLowerCase());
		if (!difficulty) return refuse('difficulty', m.practice_import_difficulty());
		const learningPoints = pointNames(cells.learning_points);
		const long = learningPoints.find((name) => name.length > MAX_LEARNING_POINT_NAME_CHARS);
		if (long) {
			refuse(
				'learning_points',
				m.practice_import_learning_point_long({ max: MAX_LEARNING_POINT_NAME_CHARS })
			);
		}

		const filed = sheet.pools && {
			pool: poolOf(sheet.pools, cells.topic),
			marks: marksOf(cells.marks)
		};

		const built = sheet.build(cells, pictures);
		const checked = validateItem({
			type: sheet.type,
			question: formattedFromMarkdown(cells.question),
			image_path: pictures.picture,
			tip: formattedFromMarkdown(cells.tip ?? ''),
			...built.own
		});
		if (!checked.ok) {
			const { path, message } = checked.issues[0];
			const own = { question: 'question', tip: 'tip', image_path: 'picture' }[String(path[0])];
			const key = own ?? built.column(path);
			return { ok: false, problem: { column: headerOf(sheet, key), message } };
		}
		return {
			ok: true,
			question: {
				payload: checked.payload,
				difficulty,
				passage: cells.passage ? titleKey(cells.passage) : null,
				learningPoints,
				...(filed && { filed })
			}
		};
	} catch (cause) {
		if (!(cause instanceof Refusal)) throw cause;
		return {
			ok: false,
			problem: { column: headerOf(sheet, cause.column), message: cause.message }
		};
	}
}

/** One row of the Passages sheet as a passage, or what is wrong with it. */
export function readPassageRow(
	written: Cells,
	pictures: Pictures = {}
): { ok: true; passage: CandidatePassage } | { ok: false; problem: RowProblem } {
	const cells = whole(PASSAGE_SHEET, written);
	const refused = (key: string, message: string) =>
		({ ok: false, problem: { column: headerOf(PASSAGE_SHEET, key), message } }) as const;
	if (cells.picture) return refused('picture', m.practice_import_picture_words());

	const checked = validatePassage({
		title: cells.title,
		body: formattedFromMarkdown(cells.text),
		image_path: pictures.picture
	});
	if (!checked.ok) {
		const { path, message } = checked.issues[0];
		const key = path[0] === 'body' ? 'text' : 'title';
		return { ok: false, problem: { column: headerOf(PASSAGE_SHEET, key), message } };
	}
	return {
		ok: true,
		passage: checked.content
	};
}

/**
 * A row as it comes off a workbook, with the number the spreadsheet shows
 * beside it. `fault` stands for a row whose cells could not be had as text,
 * or that has a picture where none can be taken.
 */
export type SheetRow = { row: number } & (
	{ cells: Cells; pictures?: Pictures } | { fault: RowProblem }
);

/**
 * The rows of a sheet that hold something to import. An empty row is no row,
 * wherever it is, and neither is an example: a teacher fills one sheet and
 * leaves the examples of the others behind. A row with a picture and no words
 * is a row.
 */
function filled(sheet: Sheet, rows: SheetRow[]): SheetRow[] {
	const keys = sheet.columns.map((column) => column.key);
	return rows.filter((row) => {
		if ('fault' in row) return true;
		const cells = whole(sheet, row.cells);
		if (cells[keys[0]].toLowerCase().startsWith(EXAMPLE_MARK.toLowerCase())) return false;
		return Object.keys(row.pictures ?? {}).length > 0 || keys.some((key) => cells[key] !== '');
	});
}

const reasonOf = ({ column, message }: RowProblem) =>
	column === null ? message : m.practice_import_at_column({ column, message });

/**
 * A workbook's rows as the candidates of an import, with the rows that need
 * fixing. `sheets` holds what was read off each sheet the workbook has; a
 * sheet it lacks is simply not there.
 *
 * `questionRows` counts every question row, good or not, which is what the
 * limit on a workbook is about.
 *
 * `workbook` says which sheets these are: a stage's, or a paper's.
 */
export function readRows(
	sheets: { sheet: Sheet; rows: SheetRow[] }[],
	workbook: Workbook = STAGE_WORKBOOK
): {
	candidates: Candidates;
	problems: ImportProblem[];
	questionRows: number;
} {
	const rowsOf = (sheet: Sheet) =>
		filled(sheet, sheets.find((each) => each.sheet === sheet)?.rows ?? []);
	const problems: ImportProblem[] = [];
	let questionRows = 0;

	// The passages are read first, so that a question can be told its title names none. Their
	// problems are listed last all the same, where their sheet is.
	const passages: CandidatePassage[] = [];
	const passageProblems: ImportProblem[] = [];
	/** The titles of the passages that need fixing: a question on one of them waits for it. */
	const broken = new Set<string>();
	const known = (title: string) => passages.some((each) => titleKey(each.title) === title);
	for (const row of rowsOf(PASSAGE_SHEET)) {
		const refused = (problem: RowProblem) =>
			passageProblems.push({ sheet: PASSAGE_SHEET.name, row: row.row, reason: reasonOf(problem) });
		if ('fault' in row) {
			refused(row.fault);
			continue;
		}
		const read = readPassageRow(row.cells, row.pictures);
		if (!read.ok) {
			if (row.cells.title) broken.add(titleKey(row.cells.title));
			refused(read.problem);
		} else if (known(titleKey(read.passage.title))) {
			refused({
				column: headerOf(PASSAGE_SHEET, 'title'),
				message: m.practice_import_passage_repeated({ title: read.passage.title })
			});
		} else {
			passages.push(read.passage);
		}
	}

	const questions: CandidateQuestion[] = [];
	/** In a paper's workbook: the pool the questions of each passage are filed in, which its first question says. */
	const passagePools = new Map<string, string>();
	for (const sheet of workbook.sheets.filter((each): each is QuestionSheet => 'build' in each)) {
		for (const row of rowsOf(sheet)) {
			questionRows += 1;
			const refused = (problem: RowProblem) =>
				problems.push({ sheet: sheet.name, row: row.row, reason: reasonOf(problem) });
			if ('fault' in row) {
				refused(row.fault);
				continue;
			}
			const read = readQuestionRow(sheet, row.cells, row.pictures);
			if (!read.ok) {
				refused(read.problem);
				continue;
			}
			const title = read.question.passage;
			if (title !== null && !known(title)) {
				const written = { title: row.cells.passage };
				refused({
					column: headerOf(sheet, 'passage'),
					message: broken.has(title)
						? m.practice_import_passage_broken(written)
						: m.practice_import_passage_unknown(written)
				});
				continue;
			}
			const { filed } = read.question;
			if (title !== null && filed) {
				// A passage is one pool's, so its questions cannot be filed under two topics.
				const pool = passagePools.get(title) ?? filed.pool;
				if (pool !== filed.pool) {
					refused({
						column: headerOf(sheet, 'topic'),
						message: m.paper_upload_passage_topic({ title: row.cells.passage })
					});
					continue;
				}
				passagePools.set(title, pool);
			}
			questions.push(read.question);
		}
	}

	return {
		candidates: { passages, questions },
		problems: [...problems, ...passageProblems],
		questionRows
	};
}
