import Foundation

/// Throwaway keys and certificates made for these tests with ssh-keygen. They sign in
/// nowhere. The certificates are signed by a throwaway CA for `fixtureKey`.
enum Fixtures {
    static let fixtureKey = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
        QyNTUxOQAAACD3f31zqY7Bcm3O25N/KHQmH4FugZg2AGmi4Cy42GfOzgAAAJBm/+2nZv/t
        pwAAAAtzc2gtZWQyNTUxOQAAACD3f31zqY7Bcm3O25N/KHQmH4FugZg2AGmi4Cy42GfOzg
        AAAEBNa3cwB2CLDIWtVsWQGLakirNGYSXEb39A1qwMUGqhtPd/fXOpjsFybc7bk38odCYf
        gW6BmDYAaaLgLLjYZ87OAAAAB2ZpeHR1cmUBAgMEBQY=
        -----END OPENSSH PRIVATE KEY-----
        """

    static let fixturePublicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPd/fXOpjsFybc7bk38odCYfgW6BmDYAaaLgLLjYZ87O"

    /// Principals deploy and root, valid in January 2020 only.
    static let expiredCertificate = "ssh-ed25519-cert-v01@openssh.com AAAAIHNzaC1lZDI1NTE5LWNlcnQtdjAxQG9wZW5zc2guY29tAAAAIM5wBOi9+sWAemaKoYp2dqlUlCGm83VfnC3xWcHlxVBAAAAAIPd/fXOpjsFybc7bk38odCYfgW6BmDYAaaLgLLjYZ87OAAAAAAAAAAcAAAABAAAACmZpeHR1cmUtaWQAAAASAAAABmRlcGxveQAAAARyb290AAAAAF4LttAAAAAAXjSVUAAAAAAAAACCAAAAFXBlcm1pdC1YMTEtZm9yd2FyZGluZwAAAAAAAAAXcGVybWl0LWFnZW50LWZvcndhcmRpbmcAAAAAAAAAFnBlcm1pdC1wb3J0LWZvcndhcmRpbmcAAAAAAAAACnBlcm1pdC1wdHkAAAAAAAAADnBlcm1pdC11c2VyLXJjAAAAAAAAAAAAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIDo7A4Jn9OnFCyOHKh1XUAliYpNvU5B+36c2r5H6nrpXAAAAUwAAAAtzc2gtZWQyNTUxOQAAAECmdy1AnR4ucFGA/UUVfkKJjduJJxrxgadgS56k04oKduznwB8KvoKzEXYb1zA1uBFoYeMrYTOmu7Q5G6RnwmkA fixture"

    /// No principals, valid always.
    static let foreverCertificate = "ssh-ed25519-cert-v01@openssh.com AAAAIHNzaC1lZDI1NTE5LWNlcnQtdjAxQG9wZW5zc2guY29tAAAAIDaLBIdQLDk61Qb0SX81Sy3DMC/eGrLlmxMZmewZhtJCAAAAIPd/fXOpjsFybc7bk38odCYfgW6BmDYAaaLgLLjYZ87OAAAAAAAAAAgAAAABAAAACmZpeHR1cmUtaWQAAAAAAAAAAAAAAAD//////////wAAAAAAAACCAAAAFXBlcm1pdC1YMTEtZm9yd2FyZGluZwAAAAAAAAAXcGVybWl0LWFnZW50LWZvcndhcmRpbmcAAAAAAAAAFnBlcm1pdC1wb3J0LWZvcndhcmRpbmcAAAAAAAAACnBlcm1pdC1wdHkAAAAAAAAADnBlcm1pdC11c2VyLXJjAAAAAAAAAAAAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIDo7A4Jn9OnFCyOHKh1XUAliYpNvU5B+36c2r5H6nrpXAAAAUwAAAAtzc2gtZWQyNTUxOQAAAEA7WNGK4YsM798pAQFwx5d/9aHsepf0wTzdFW+B6RYPeTjY6VSZGlwj0xsPcN79n7me4LEKwaerBk//KdPqsLwH fixture"

    /// Signed by the same CA, for another key.
    static let otherKeyCertificate = "ssh-ed25519-cert-v01@openssh.com AAAAIHNzaC1lZDI1NTE5LWNlcnQtdjAxQG9wZW5zc2guY29tAAAAIFwaTy0wHLwZAYMIE63rQac+A+eZjP3rRXC1444peIeZAAAAIFTLVN49I1gxoS+eulVxX5lMBfd24HlBkJaM3d403E+UAAAAAAAAAAAAAAABAAAABW90aGVyAAAABQAAAAF4AAAAAAAAAAD//////////wAAAAAAAACCAAAAFXBlcm1pdC1YMTEtZm9yd2FyZGluZwAAAAAAAAAXcGVybWl0LWFnZW50LWZvcndhcmRpbmcAAAAAAAAAFnBlcm1pdC1wb3J0LWZvcndhcmRpbmcAAAAAAAAACnBlcm1pdC1wdHkAAAAAAAAADnBlcm1pdC11c2VyLXJjAAAAAAAAAAAAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIDo7A4Jn9OnFCyOHKh1XUAliYpNvU5B+36c2r5H6nrpXAAAAUwAAAAtzc2gtZWQyNTUxOQAAAEDsQeyrkCqNLrSMpys9vTuCVLP51458bidPLKdPFKVdiVAPTiwltGNU7qquW6YrUHBQYruUaQB1AJ6Kh5Mf6Y4E"

    static let caFingerprint = "SHA256:SUQ+BubSf1J74BIcjiU+Qe2xU/QXjSH6IhYb7tldf04"

    /// A 2048-bit RSA key in PEM PKCS#1 form, as old ssh-keygen and OpenSSL write it.
    static let pemRsaKey = """
        -----BEGIN RSA PRIVATE KEY-----
        MIIEpAIBAAKCAQEAvCsyZQRzFFW01c9P+dxmE+dVQcjue95F3XwJWDKW7reBz90P
        Pmce4WTNqh5ONldCPWaAQ2DemmJNsvMQfivW2PILHhLDkpODCHuhTzmiJw9e90uU
        1GpqiA7Hs4p2BI8YfhdalFFtZnIDWL11QEUTwZe4553n5r46Wrinic3RjWSVHxox
        Agj1xkkj1xnkNBIqcoaZL9rZOdgk2H/SRIsYyPGdK1M+7Dz4KcSJRXp4MSrWDXXl
        X2xbr/Y1jCyryL9NCWOdWHWr0CKrnGgcrAc5pzeFriVrr13UGdK7pJOcBK3fI6WP
        I7N2upUm8WGGHpW461+eeGdJyqE47yt8ngqFFQIDAQABAoIBAB15Ap6x8Lh5qCZp
        H1S6gb6SWFdCeqAqM3U6jVgkLGHdmlaNgGq8yihxmokP0B5Q0o49dM+Y56T0ysjB
        q46nnTJDzxv5wmo98qMsghqfo1dM4AoJ65jNxjvjXMIxaMTUCPkO/WAH1QPbzcxj
        eG8Fos+KzSpyIDWTDB7Tl2JNO4pStwtGsWfw/jgB1DOH/NEVkmyzY8SmYrJYMcY9
        ttNFFwYv50iWLqH9UocMeEooQu5cY9PAzK1ls7QtVdTq2nus4cM80hdqRzTmxIxr
        Br56OUpUjApggeC/H1ut+c1YT9n9ymoziGTlxIPxv4U1xb04mRLdFG9pNdqQLLEN
        QONtacECgYEA3JB6I+xLb+GGX95FnPH0UaXYzvjYM7jkpJV3AMXNo08aGkNByCHV
        b5GE5cg5cWuIPLRYtk/kxJQFRU3lkugPUQOMgbejiG+kyOHz098Ufx1g0qmkBBFh
        LFQ7u1/ro/bBRYLGO+8OT+pKKRihj6DrMbdioXT5lPenO7aKmgrnxeUCgYEA2mZU
        hLoapET5hs/zBQSoK+PNU4Dzcy7t3KAetpYPbSoQPHD46yCYWflpVBFHYjuwXFft
        HYxqTymugBxX68ytWt0AGYCj4rSP58lNuXaCju5Y7A4krL31eGR39vubS4SeTlzD
        08fudloGbCDkM14PUx5jG0b49bJH17tpGQZYz3ECgYEAuAnloGveVjB8CypQM7DA
        CBC2Y5zH6gBw59O/RGnIOGgcg6VzEicJDNsDZSg4pibvupdRHm5zmINaEoX49Sel
        ABhR+TrdvU5K1UOUTElrtNUyoRTjwnEt/+sZHDPhTyLqCbIg7ol+C7iWwMvIoyvG
        k+lM5yPPzTkH1Y9u/zHySvECgYAXfLnKLFmBIQnUvbhc6ctMLQt/13ZXBMz/1Rh4
        elreWo+0cFHUt4Sq6G+zYshSgCjPRYVykA8+xDTIAkRST4i1JN9F3tfBIbn4K2X4
        dA5GYMufV0YKbcNgVy2vmg9xZ6m+s6s7s1ypzbSzHDZub8cmITZ3UIKlqa6gPL9o
        uY4DgQKBgQCGqbAe+zqN0fPkdfDhaZh6JGznqEdyxcT5tb29Ogu1MSx/A06MdOAw
        apCgd4gN/c9BPs9PJ3k8IrUtDHsVyuDGuLyvpvvj/WXk8lWZgjf+EJY1eWU5eheB
        j9e2FRGZOeV0tSw034tNVfa1jfkn9+VqsjjKyDE1i7H4UiHfAee70Q==
        -----END RSA PRIVATE KEY-----
        """

    /// Two more public keys, for host keys.
    static let hostKeyA = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGp4yrtFmF7fCm0sMbvD0YptRq4SRgVEYp3LB+mEzFLE"
    static let hostKeyB = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBFwbHshiDqvkcAoC6amrosqXPwNnXoOImQW8OsKozJ6WnXb3yhM0ONc8lAbljrAV2iA3eeVbGOA5WtNi0UxlSNk="
}
