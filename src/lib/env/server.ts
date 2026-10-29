import "server-only";

type ServerEnv = {
  supabaseUrl: string;
  supabasePublishableKey: string;
  supabaseSecretKey: string;
  staffSharedAccessCode: string;
  loginRateLimitPepper: string;
};

let cachedEnv: ServerEnv | undefined;

function required(name: string): string {
  const value = process.env[name];
  if (!value) {
    throw new Error(`Missing required server environment variable: ${name}`);
  }
  return value;
}

export function getServerEnv(): ServerEnv {
  if (!cachedEnv) {
    cachedEnv = {
      supabaseUrl: required("NEXT_PUBLIC_SUPABASE_URL"),
      supabasePublishableKey: required("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"),
      supabaseSecretKey: required("SUPABASE_SECRET_KEY"),
      staffSharedAccessCode: required("STAFF_SHARED_ACCESS_CODE"),
      loginRateLimitPepper: required("LOGIN_RATE_LIMIT_PEPPER"),
    };
  }

  return cachedEnv;
}
