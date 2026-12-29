import nextPWA from 'next-pwa';

/** @type {import('next').NextConfig} */
const IS_DEV = process.env.NODE_ENV !== 'production';

const nextConfig = {
  distDir: process.env.NEXT_DIST_DIR || '.next',
  experimental: {
    typedRoutes: true
  },
  images: {
    remotePatterns: [
      {
        protocol: 'https',
        hostname: '**'
      }
    ],
    unoptimized: IS_DEV
  }
};

const withPWA = nextPWA({
  dest: 'public',
  disable: process.env.NODE_ENV === 'development',
  register: true,
  skipWaiting: true,
  runtimeCaching: [
    {
      urlPattern: /^https:\/\/[^/]+\/api\/.*$/i,
      handler: 'NetworkFirst',
      options: {
        cacheName: 'api-cache',
        networkTimeoutSeconds: 10
      }
    },
    {
      urlPattern: /^https:\/\/[^/]+\/_next\/image\?url=/i,
      handler: 'CacheFirst',
      options: {
        cacheName: 'image-cache',
        expiration: {
          maxEntries: 60,
          maxAgeSeconds: 7 * 24 * 60 * 60
        }
      }
    }
  ]
});

export default withPWA(nextConfig);

