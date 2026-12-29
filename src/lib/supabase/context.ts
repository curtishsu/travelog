import { headers } from 'next/headers';
import { createClient } from '@supabase/supabase-js';

import { createEncryptedFetch } from '@/lib/encryption/encrypted-fetch';
import { createTextCipher, parseMasterKey, type TextCipher } from '@/lib/encryption/text-cipher';
import { env } from '@/lib/env';
import { createSupabaseServerClient } from '@/lib/supabase/server';
import { createSupabaseServiceClient } from '@/lib/supabase/service';
import type { Database } from '@/types/database';

type ServerSupabaseClient = ReturnType<typeof createSupabaseServerClient>;
type ServiceSupabaseClient = ReturnType<typeof createSupabaseServiceClient>;
export type RequestSupabaseClient = ServerSupabaseClient | ServiceSupabaseClient;

type SupabaseWithAuth = {
  supabase: RequestSupabaseClient;
  user: { id: string } | null;
  isDemoMode: boolean;
  authError?: unknown;
};

let cachedDemoUserId: string | null = null;

function isAuthDisabled() {
  return process.env.AUTH_DISABLED === 'true';
}

async function ensureDemoUser(serviceClient: ServiceSupabaseClient) {
  if (cachedDemoUserId) {
    return cachedDemoUserId;
  }

  const email = process.env.DEMO_USER_EMAIL;
  const password = process.env.DEMO_USER_PASSWORD;

  if (!email || !password) {
    throw new Error(
      'DEMO_USER_EMAIL and DEMO_USER_PASSWORD must be set when AUTH_DISABLED is true.'
    );
  }

  const listResult = await serviceClient.auth.admin.listUsers({ perPage: 1000 });
  if ('error' in listResult && listResult.error) {
    throw listResult.error;
  }

  const existingUser = listResult.data.users.find(
    (candidate) => candidate.email?.toLowerCase() === email.toLowerCase()
  );

  if (existingUser?.id) {
    cachedDemoUserId = existingUser.id;
    return cachedDemoUserId;
  }

  const createResult = await serviceClient.auth.admin.createUser({
    email,
    password,
    email_confirm: true
  });

  if (createResult.error || !createResult.data.user?.id) {
    throw createResult.error ?? new Error('Failed to create demo user.');
  }

  cachedDemoUserId = createResult.data.user.id;
  return cachedDemoUserId;
}

/** Mobile apps send the Supabase access token in a header because they have no cookies. */
function getBearerToken() {
  const match = /^Bearer\s+(\S+)$/i.exec(headers().get('authorization') ?? '');
  return match?.[1] ?? null;
}

function createTokenClient(token: string, customFetch: typeof fetch) {
  return createClient<Database>(env.SUPABASE_URL, env.SUPABASE_ANON_KEY, {
    global: { fetch: customFetch, headers: { Authorization: `Bearer ${token}` } },
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false }
  }) as unknown as ServerSupabaseClient;
}

export async function getSupabaseForRequest(): Promise<SupabaseWithAuth> {
  // The client exists before we know who is signed in, so the cipher is filled in afterwards.
  let cipher: TextCipher | null = null;
  const encryptedFetch = createEncryptedFetch(() => {
    if (!cipher) {
      throw new Error('Sign in before reading or saving encrypted text.');
    }
    return cipher;
  });
  const setCipherFor = (userId: string) => {
    cipher = createTextCipher(parseMasterKey(env.TEXT_ENCRYPTION_KEY), userId);
  };

  if (isAuthDisabled()) {
    const serviceClient = createSupabaseServiceClient(encryptedFetch);
    const userId = await ensureDemoUser(serviceClient);
    setCipherFor(userId);
    return {
      supabase: serviceClient,
      user: { id: userId },
      isDemoMode: true
    };
  }

  const token = getBearerToken();
  const supabase = token
    ? createTokenClient(token, encryptedFetch)
    : createSupabaseServerClient(encryptedFetch);
  const {
    data: { user },
    error
  } = await (token ? supabase.auth.getUser(token) : supabase.auth.getUser());

  if (error || !user) {
    return {
      supabase,
      user: null,
      isDemoMode: false,
      authError: error
    };
  }

  setCipherFor(user.id);

  return {
    supabase,
    user,
    isDemoMode: false
  };
}

