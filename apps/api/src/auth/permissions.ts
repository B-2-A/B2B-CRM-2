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
  'contacts.read',
  'contacts.write',
  'activities.read',
  'activities.write',
  'tasks.read',
  'tasks.read_all',
  'tasks.write',
  'customers.import',
  'customers.export',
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
    permissions: [
      'customers.read', 'customers.read_all', 'customers.write', 'customers.archive', 'members.read',
      'contacts.read', 'contacts.write', 'activities.read', 'activities.write',
      'tasks.read', 'tasks.read_all', 'tasks.write', 'customers.import', 'customers.export',
    ],
  },
  rep: {
    name: 'Sales Representative',
    // No import/export for reps: export is the main bulk data-exfiltration path.
    permissions: [
      'customers.read', 'customers.write', 'contacts.read', 'contacts.write',
      'activities.read', 'activities.write', 'tasks.read', 'tasks.write',
    ],
  },
};
