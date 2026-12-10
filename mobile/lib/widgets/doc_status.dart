import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models.dart';

final _date = DateFormat('d/M/y');

String formatDate(DateTime d) => _date.format(d);

/// Icona e colore di uno stato documento:
/// ❗ da caricare, ⚠ in attesa, ✓ valido (e le varianti rifiutato/scaduto).
(IconData, Color) docStateLook(DocState s) => switch (s) {
      DocState.missing => (Icons.error, Colors.red.shade600),
      DocState.rejected => (Icons.cancel, Colors.red.shade600),
      DocState.expired => (Icons.event_busy, Colors.red.shade600),
      DocState.pending => (Icons.warning_amber_rounded, Colors.amber.shade800),
      DocState.expiring => (Icons.schedule, Colors.orange.shade700),
      DocState.valid => (Icons.check_circle, Colors.green.shade600),
    };

class DocStateIcon extends StatelessWidget {
  final DocState state;
  final double size;
  const DocStateIcon(this.state, {super.key, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = docStateLook(state);
    return Icon(icon, color: color, size: size);
  }
}

/// Descrizione breve dello stato, per gli elenchi.
String docStateText(DocSlot slot) {
  final d = slot.document;
  return switch (slot.state) {
    DocState.missing =>
      slot.type.required ? 'Da caricare' : 'Facoltativo: non caricato',
    DocState.pending => d != null && d.aiChecking
        ? 'Controllo automatico in corso…'
        : 'In attesa di convalida',
    DocState.rejected => d != null && d.rejectReason.isNotEmpty
        ? 'Rifiutato: ${d.rejectReason}'
        : 'Rifiutato: ricaricalo',
    DocState.expired => 'Scaduto il ${formatDate(d!.expiresOn!)}: ricaricalo',
    DocState.expiring => 'Scade il ${formatDate(d!.expiresOn!)}',
    DocState.valid => d?.expiresOn != null
        ? 'Valido fino al ${formatDate(d!.expiresOn!)}'
        : 'Convalidato',
  };
}

/// Riga dell'abbonamento: "attivo fino al", "scaduto il" o senza limite.
(String, Color?) subscriptionText(DateTime? until, BuildContext context) {
  if (until == null) return ('Abbonamento senza scadenza', null);
  if (isPast(until)) {
    return ('Abbonamento scaduto il ${formatDate(until)}', Colors.red.shade600);
  }
  final days = until.difference(today()).inDays;
  if (days <= 7) {
    return (
      'Abbonamento in scadenza il ${formatDate(until)}',
      Colors.orange.shade700
    );
  }
  return ('Abbonamento attivo fino al ${formatDate(until)}', null);
}
