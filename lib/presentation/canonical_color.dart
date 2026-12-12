import 'dart:ui';

/// Converts a domain-validated `#RRGGBB` value into an opaque display color.
Color colorFromCanonicalRgb(String value) =>
    Color(int.parse('FF${value.substring(1)}', radix: 16));
