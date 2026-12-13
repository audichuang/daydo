// User profile read tool (spec/mcp.md 8): get_user_profile.
import { wallClockAt } from '../../domain/schedule';
import { isLiveRow } from '../../serverops/values';
import { openSession, resolveTimeZone, type ToolDef } from '../toolkit';

export function profileTools(): ToolDef[] {
  return [
    {
      name: 'get_user_profile',
      description:
        'Return the current user profile and server clock context: name, member_id, inbox_project_id, now (epoch ms), today (YYYY-MM-DD), and timezone. The returned timezone is the server DEFAULT_TIMEZONE unless a timezone argument is passed; call this to know today and the default timezone before creating or filtering dated tasks.',
      inputSchema: {
        type: 'object',
        properties: {
          timezone: {
            type: 'string',
            description:
              'Optional IANA time zone (for example Asia/Taipei) used to compute `today`. When omitted, uses and returns the server DEFAULT_TIMEZONE.',
          },
        },
      },
      run: async (args, ctx) => {
        const timezone = resolveTimeZone(args, ctx);
        const { snapshot, now } = await openSession(ctx);
        const me = snapshot.meMemberId ? snapshot.findRow('member', snapshot.meMemberId) : undefined;
        const name = me && isLiveRow(me.row) && typeof me.row.name === 'string' ? me.row.name : null;
        return {
          name,
          member_id: snapshot.meMemberId,
          inbox_project_id: snapshot.inboxProjectId,
          now,
          today: wallClockAt(now, timezone).day,
          timezone,
        };
      },
    },
  ];
}
