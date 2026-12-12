// Member read tools (spec/mcp.md 8): list_project_members.
import { compareKeys, isLiveRow } from '../../serverops/values';
import { openSession, requireStr, type ToolDef } from '../toolkit';
import { PROJECT_ID, requireLiveProject } from './tasksRead';

export function memberTools(): ToolDef[] {
  return [
    {
      name: 'list_project_members',
      description:
        'List the active members of a project (list), sorted by when they joined (createdAt). Returns [{member_id, name, role, is_me}]. Use this to discover valid `assignee_id` values before assigning tasks in a shared list.',
      inputSchema: {
        type: 'object',
        required: ['project_id'],
        properties: { project_id: PROJECT_ID },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const { snapshot } = await openSession(ctx);
        requireLiveProject(snapshot, projectId);
        return snapshot
          .rows('projectMember')
          .filter((pm) => pm.row.projectId === projectId && isLiveRow(pm.row))
          .sort(
            (a, b) =>
              Number(a.row.createdAt ?? 0) - Number(b.row.createdAt ?? 0) ||
              compareKeys(String(a.row.memberId), String(b.row.memberId)),
          )
          .map((pm) => {
            const memberId = String(pm.row.memberId);
            const member = snapshot.findRow('member', memberId);
            const name =
              member && isLiveRow(member.row) && typeof member.row.name === 'string'
                ? member.row.name
                : null;
            return {
              member_id: memberId,
              name,
              role: String(pm.row.role ?? 'viewer'),
              is_me: snapshot.meMemberId !== null && memberId === snapshot.meMemberId,
            };
          });
      },
    },
  ];
}
