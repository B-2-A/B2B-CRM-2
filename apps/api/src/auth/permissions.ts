/** Permission catalogue. Must match the seed in db/migrations/0001_foundation.sql. */
export const PERMISSIONS = [
  'customers.read',
  'customers.read_all',
  'customers.write',
  'customers.archive',
  'members.read',
  'members.manage',
  'roles.manage',
  'audit.read',
  'company.manage',
] as const;
export type Permission = (typeof PERMISSIONS)[number];

export interface RoleTemplate {
  name: string;
  permissions: Permission[];
}

/** Default roles created for every new company. Companies can later edit them (Phase 2+). */
export const DEFAULT_ROLES: Record<string, RoleTemplate> = {
  admin: { name: 'Company Admin', permissions: [...PERMISSIONS] },
  manager: {
    name: 'Manager',
    permissions: ['customers.read', 'customers.read_all', 'customers.write', 'customers.archive', 'members.read'],
  },
  rep: { name: 'Sales Representative', permissions: ['customers.read', 'customers.write'] },
};
