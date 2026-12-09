// Maps a Google id_token / userinfo into a VeroMaps identity.
// Google gives us: sub, email, email_verified, name, picture.
local claims = {
  email_verified: false,
} + std.extVar('claims');

{
  identity: {
    traits: {
      // Only set the email if Google returned one (the scope "email" is requested).
      [if 'email' in claims then 'email' else null]: claims.email,
      [if 'picture' in claims && claims.picture != '' then 'avatar' else null]: claims.picture,
    },
    // Google already verified the address, so skip our own verification e-mail.
    verified_addresses: if 'email' in claims && claims.email_verified then [
      { via: 'email', value: claims.email },
    ] else [],
  },
}
