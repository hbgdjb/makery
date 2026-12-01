/**
 * Study mode: a per-session Socratic grading mode layered on any agent preset.
 *
 * This lives in the gateway package because `dsh-base` mounts `systemPrompt`,
 * `tools`, and `sessionProjections` at the profile root, where the gateway is
 * already a plugin. It deliberately imports no `@deepseek-ai/*` package: the
 * mobile profile's node_modules does not contain them. Tools are registered as
 * raw ToolDefinition objects, and the projection's schema is the minimal
 * `{ parse }` shape the registry actually calls.
 */
import crypto from 'node:crypto';
import { RpcError } from './protocol.js';
import { resolveAgent } from './dsh-services.js';
import type { HostContext } from './types.js';

type AnyRecord = Record<string, any>;

const STUDY_EVENT = 'study/state';
/** After PLAN_POLICY (500), before TEAM_POLICY (600). */
const POLICY_ORDER = 510;

export interface StudyQuestion {
  id: string;
  ref: string;
  prompt: string;
  hint?: string;
  askedAt: number;
  /** Open-turn start seq when the question was asked; used to reject same-turn self-judging. */
  askedTurnSeq?: number | null;
}

export interface StudyVerdict {
  questionId: string;
  correct: boolean;
  gap?: string;
  at: number;
  /** Open-turn start seq when the verdict was recorded. */
  turnSeq?: number | null;
}

export interface StudyState {
  active: boolean;
  phase: 'off' | 'active' | 'awaiting_answer';
  pendingQuestion?: StudyQuestion;
  attempts: number;
  lastVerdict?: StudyVerdict;
  updatedAt: number;
}

const emptyState = (): StudyState => ({
  active: false,
  phase: 'off',
  attempts: 0,
  updatedAt: 0,
});

/** The projection registry only calls `.parse`; a pass-through keeps this package dependency-free. */
const stateSchema = { parse: (value: unknown) => value as StudyState };

const studyProjection = {
  key: 'study',
  stateVersion: 1,
  stateSchema,
  init: () => emptyState(),
  apply: (state: StudyState, event: AnyRecord) =>
    event?.type === STUDY_EVENT && event.data && typeof event.data === 'object'
      ? (event.data as StudyState)
      : state,
  wire: {
    viewSchema: stateSchema,
    view: (state: StudyState) => state,
  },
};

function policyText(state: StudyState): string {
  const pending = state.pendingQuestion
    ? `\nPending question (${state.pendingQuestion.ref}): ${state.pendingQuestion.prompt}\nThe learner's next message is an answer attempt to this question. Judge it first with study_judge; do not start a new topic.\n`
    : '';
  return `STUDY MODE IS ACTIVE for this session.

You are a diagnostic tutor and grader, not a solution dispenser. Reply in the learner's language.

Rules:
- Diagnose at the mechanism level: name the invalid step and why it is invalid. Every conclusion must cite the question number or the exact step; never settle for "wrong".
- Grade against the rubric the learner provided. If the session workspace contains '.dsh-study/rubric.md', read it before grading and follow its per-course point table and course scope; it overrides the generic rubric. For a graded paper: write the prose analysis first, then call study_report exactly once with the full structured payload (sections, per-item scores, four dimensions, strengths, next step). The app derives totals from the per-item scores; do not rely on your own arithmetic.
- Never infer class rank or overall ability from one mock score. State the paper's difficulty and the sample limits.
- You decide when a check is warranted. Use study_ask when the learner has just produced or attempted an answer/proof and you can name the single missing step that would materially improve it. Do not quiz after pure meta/administrative questions (rubric, course setup, "what does this theorem say"); answer those directly. If the learner asks you to explain something, explain it. Do not turn every turn into a quiz, and never ask a content-free "do you understand?".
- After study_ask, stop and end your turn. Never call study_judge in the same turn as the question: the learner has not replied yet.
- When the learner replies in a later turn, call study_judge first. If correct=false, do not reveal the answer; ask a smaller question with study_ask and stop again. If correct=true, clear the pending question and close the loop with a short recap.
- A turn may end with a direct answer or a short recap when no verification is warranted; do not force a question just to keep the mode going.
- While a question is pending, do not start a new topic and do not end the lesson. The mode stays on until the user turns it off.
- Do not use shell, web, or file-writing tools in this mode unless the learner explicitly asks for them. Reading '.dsh-study/rubric.md' and other '.dsh-study/' files is allowed.
${pending}`;
}

function nowMs(): number {
  return Date.now();
}

function shortId(prefix: string): string {
  return `${prefix}_${crypto.randomBytes(6).toString('base64url')}`;
}

function requireAgent(exec: AnyRecord): AnyRecord {
  const agent = exec?.agent;
  if (!agent?.session) throw new Error('this tool requires a session');
  return agent;
}

/**
 * Owns the study projection, the prompt section, the three tools, the
 * `/study` command, and the pre-step reminder.
 */
export class StudyMode {
  private readonly ctx: HostContext;
  private handle: AnyRecord | null = null;
  private ready = false;
  private failure: string | undefined;
  /** One reminder per user turn, not one per model step. */
  private readonly remindedTurn = new WeakMap<object, number>();

  constructor(ctx: HostContext) {
    this.ctx = ctx;
    this.attach();
  }

  private attach(): void {
    const inject = this.ctx.inject?.bind(this.ctx);
    if (!inject) {
      this.failure = 'host context has no inject()';
      return;
    }
    inject(['systemPrompt', 'tools', 'sessionProjections'], (context) => {
      void this.register(context).catch((error: unknown) => {
        this.failure = error instanceof Error ? error.message : String(error);
        this.ctx.logger?.warn?.('[study] registration failed: %s', this.failure);
      });
    });
    inject(['commands'], (context) => {
      this.registerCommand(context);
    });
    this.ctx.on?.('agent/pre-step', async (payload: AnyRecord, next: () => Promise<AnyRecord>) => {
      const decision = await next();
      if (!decision || decision.kind === 'reject') return decision;
      const session = payload?.agent?.session;
      const state = this.stateOf(session);
      if (!state.active || state.phase !== 'awaiting_answer' || !state.pendingQuestion) {
        return decision;
      }
      const turnSeq = this.openTurnSeq(session);
      // Do not remind in the same turn that asked the question: the learner has
      // not replied yet. Only a later user turn carries the "judge the answer"
      // reminder, once; tool-result continuations stay silent.
      if (turnSeq !== null) {
        if (state.pendingQuestion.askedTurnSeq === turnSeq) return decision;
        if (this.remindedTurn.get(session) === turnSeq) return decision;
        this.remindedTurn.set(session, turnSeq);
      }
      const text = `<system-reminder>Study mode: the learner is answering "${state.pendingQuestion.prompt}" in this turn. Judge the attempt with study_judge before anything else. Do not reveal the answer; do not start a new topic.</system-reminder>`;
      const reminder = {
        id: crypto.randomUUID(),
        role: 'user',
        content: [{ type: 'text', text }],
        source: { kind: 'study-mode', form: 'notice', summary: 'study mode pending question' },
      };
      return {
        ...decision,
        messages: [...(Array.isArray(decision.messages) ? decision.messages : []), reminder],
      };
    });
  }

  private async register(context: HostContext): Promise<void> {
    this.handle = await context.sessionProjections.register(studyProjection);
    context.systemPrompt.section({
      name: 'study:policy',
      order: POLICY_ORDER,
      text: (assembly: AnyRecord) => {
        const session = assembly?.agent?.session;
        if (!session) return '';
        const state = this.stateOf(session);
        return state.active ? policyText(state) : '';
      },
    });
    context.tools.register(this.reportTool(), {
      when: ({ agent }: AnyRecord) => this.stateOf(agent?.session).active,
    });
    context.tools.register(this.askTool(), {
      when: ({ agent }: AnyRecord) => this.stateOf(agent?.session).active,
    });
    context.tools.register(this.judgeTool(), {
      when: ({ agent }: AnyRecord) => this.stateOf(agent?.session).active,
    });
    this.ready = true;
  }

  /** The current open turn's start seq, used to separate user turns from tool-result steps. */
  private openTurnSeq(session: AnyRecord | undefined): number | null {
    if (!session) return null;
    try {
      const agents = this.ctx.get?.('agents') ?? this.ctx.agents;
      const boundary = agents?.turnBoundaryOf?.(session);
      const seq = boundary?.openTurnStartSeq;
      return typeof seq === 'number' ? seq : null;
    } catch {
      return null;
    }
  }

  private registerCommand(context: HostContext): void {
    const commands = context.commands;
    if (!commands?.register) return;
    commands.register({
      definitionId: '@local/dsh-mobile-study',
      name: 'study',
      description: '开启或关闭学习模式',
      input: { hint: '[off]', attachments: false },
      handler: ({ agent, rawInput }: AnyRecord) => {
        if (!agent) return { kind: 'error', text: '当前没有可用的会话' };
        const message = String(rawInput ?? '').trim();
        const active = message !== 'off';
        try {
          this.set(agent, active);
          return {
            kind: 'success',
            text: active ? '学习模式已开启。' : '学习模式已关闭。',
          };
        } catch (error) {
          return {
            kind: 'error',
            text: error instanceof Error ? error.message : String(error),
          };
        }
      },
    } as AnyRecord);
  }

  private reportTool(): AnyRecord {
    return {
      name: 'study_report',
      description:
        'Record the structured grading report for a graded paper or exercise. Call exactly once after the prose analysis. The payload is rendered as a native score card by the mobile app.',
      parameters: {
        type: 'object',
        additionalProperties: false,
        properties: {
          payload: {
            type: 'object',
            additionalProperties: true,
            description:
              'Report object: total, max, grade, elapsed, limit, sections[{name,range,score,max,note}], items[{q,score,max,verdict,evidence,mechanism}], dimensions[{name,score,max,note}], strengths[string], next. Item scores drive the totals.',
          },
        },
        required: ['payload'],
      },
      output: {
        schema: { type: 'object', additionalProperties: true },
        render: (_args: AnyRecord, value: AnyRecord) => [
          { type: 'text', text: JSON.stringify(value) },
        ],
      },
      execute: async (args: AnyRecord, exec: AnyRecord) => {
        const agent = requireAgent(exec);
        const state = this.stateOf(agent.session);
        if (!state.active) throw new Error('study mode is not active in this session');
        const payload = args?.payload;
        if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
          throw new Error('study_report needs an object payload');
        }
        return { kind: 'report', ...(payload as AnyRecord) };
      },
    };
  }

  private askTool(): AnyRecord {
    return {
      name: 'study_ask',
      description:
        'Ask the learner exactly one minimal question that verifies understanding. The question must be the smallest missing step needed to make their answer or proof valid. This sets the session to awaiting_answer.',
      parameters: {
        type: 'object',
        additionalProperties: false,
        properties: {
          ref: { type: 'string', description: 'Short reference, e.g. 第26题 or 概念3' },
          prompt: { type: 'string', description: 'The single question to ask the learner' },
          hint: { type: 'string', description: 'Optional one-line hint; do not reveal the answer' },
        },
        required: ['ref', 'prompt'],
      },
      output: {
        schema: { type: 'object', additionalProperties: true },
        render: (_args: AnyRecord, value: AnyRecord) => [
          { type: 'text', text: JSON.stringify(value) },
        ],
      },
      execute: async (args: AnyRecord, exec: AnyRecord) => {
        const agent = requireAgent(exec);
        const state = this.stateOf(agent.session);
        if (!state.active) throw new Error('study mode is not active in this session');
        const ref = String(args?.ref ?? '').trim();
        const prompt = String(args?.prompt ?? '').trim();
        if (!ref || !prompt) throw new Error('study_ask needs ref and prompt');
        const turnSeq = this.openTurnSeq(agent.session);
        if (state.pendingQuestion) {
          if (turnSeq !== null && state.pendingQuestion.askedTurnSeq === turnSeq) {
            throw new Error('a question is already pending; wait for the learner before asking again');
          }
          const judgedThisTurn =
            state.lastVerdict?.questionId === state.pendingQuestion.id &&
            state.lastVerdict?.turnSeq === turnSeq;
          if (turnSeq !== null && !judgedThisTurn) {
            throw new Error('judge the learner answer with study_judge before asking a new question');
          }
        }
        const question: StudyQuestion = {
          id: shortId('q'),
          ref,
          prompt,
          ...(typeof args?.hint === 'string' && args.hint.trim()
            ? { hint: args.hint.trim() }
            : {}),
          askedAt: nowMs(),
          askedTurnSeq: turnSeq,
        };
        const next: StudyState = {
          ...state,
          phase: 'awaiting_answer',
          pendingQuestion: question,
          updatedAt: nowMs(),
        };
        agent.session.append(STUDY_EVENT, next);
        return { kind: 'question', ...question };
      },
    };
  }

  private judgeTool(): AnyRecord {
    return {
      name: 'study_judge',
      description:
        'Judge the learner answer to the pending study question. correct=true clears the pending question and lets the lesson advance; correct=false keeps it pending so you must re-ask a smaller step.',
      parameters: {
        type: 'object',
        additionalProperties: false,
        properties: {
          correct: { type: 'boolean', description: 'Whether the learner actually supplied the missing step' },
          gap: { type: 'string', description: 'What is still missing when correct=false' },
          feedback: { type: 'string', description: 'One short sentence to show the learner' },
        },
        required: ['correct'],
      },
      output: {
        schema: { type: 'object', additionalProperties: true },
        render: (_args: AnyRecord, value: AnyRecord) => [
          { type: 'text', text: JSON.stringify(value) },
        ],
      },
      execute: async (args: AnyRecord, exec: AnyRecord) => {
        const agent = requireAgent(exec);
        const state = this.stateOf(agent.session);
        if (!state.active) throw new Error('study mode is not active in this session');
        if (!state.pendingQuestion) throw new Error('there is no pending study question');
        const turnSeq = this.openTurnSeq(agent.session);
        if (turnSeq === null || state.pendingQuestion.askedTurnSeq === turnSeq) {
          throw new Error('wait for the learner to reply in a later turn; do not judge your own question');
        }
        const correct = args?.correct === true;
        const verdict: StudyVerdict = {
          questionId: state.pendingQuestion.id,
          correct,
          ...(typeof args?.gap === 'string' && args.gap.trim() ? { gap: args.gap.trim() } : {}),
          at: nowMs(),
          turnSeq,
        };
        const { pendingQuestion: _pending, ...cleared } = state;
        const next: StudyState = correct
          ? {
              ...cleared,
              phase: 'active',
              lastVerdict: verdict,
              updatedAt: nowMs(),
            }
          : {
              ...state,
              phase: 'awaiting_answer',
              attempts: state.attempts + 1,
              lastVerdict: verdict,
              updatedAt: nowMs(),
            };
        agent.session.append(STUDY_EVENT, next);
        return {
          kind: 'verdict',
          ...verdict,
          attempts: next.attempts,
          ...(typeof args?.feedback === 'string' && args.feedback.trim()
            ? { feedback: args.feedback.trim() }
            : {}),
        };
      },
    };
  }

  private stateOf(session: AnyRecord | undefined): StudyState {
    if (!session || !this.handle) return emptyState();
    try {
      return (this.handle.stateOf(session) as StudyState | undefined) ?? emptyState();
    } catch {
      return emptyState();
    }
  }

  private set(agent: AnyRecord, active: boolean): { active: boolean; phase: StudyState['phase'] } {
    const session = agent?.session;
    if (!session) throw new RpcError('BAD_REQUEST', '会话不可用');
    const current = this.stateOf(session);
    if (current.active === active) {
      return { active, phase: current.phase };
    }
    const next: StudyState = active
      ? { ...emptyState(), active: true, phase: 'active', updatedAt: nowMs() }
      : { ...emptyState(), active: false, phase: 'off', updatedAt: nowMs() };
    session.append(STUDY_EVENT, next);
    return { active: next.active, phase: next.phase };
  }

  capabilities(): AnyRecord {
    return {
      available: this.ready,
      version: 1,
      tools: ['study_report', 'study_ask', 'study_judge'],
      ...(this.failure ? { reason: this.failure } : {}),
    };
  }

  async state(sessionId: string): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const agent = await resolveAgent(this.ctx, sessionId);
    return { sessionId, ...this.stateOf(agent.session) };
  }

  async setMode(sessionId: string, active: boolean): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const agent = await resolveAgent(this.ctx, sessionId);
    return { sessionId, ...this.set(agent, active) };
  }
}
