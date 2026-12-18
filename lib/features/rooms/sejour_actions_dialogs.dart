import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/user_error.dart';
import '../../core/devise.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../../services/operations_service.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../widgets/refus.dart';

// Prolonger un séjour, changer de chambre : depuis le menu ⋮ d'une
// chambre occupée (décembre 2026). Avant, il n'y avait ni l'un ni l'autre.

String _jjmm(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

/// Exécute [operation] ; un refus du serveur ou une erreur s'affiche, et
/// la fenêtre reste ouverte. Renvoie vrai si c'est fait.
Future<bool> _executer(String quoi, BuildContext context,
    Future<void> Function() operation) async {
  try {
    await operation();
    return true;
  } on OperationRefusee catch (e) {
    if (context.mounted) signalerRefus(context, e);
  } catch (e, st) {
    signalerErreur(e, st, quoi);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          backgroundColor: BsColors.danger,
          content: Text("Ça n'a pas pu être enregistré : $e",
              style:
                  BsType.body(13, w: FontWeight.w600, color: Colors.white))));
    }
  }
  return false;
}

Widget _boutonPrincipal({
  required Key key,
  required bool busy,
  required VoidCallback? onPressed,
  required IconData icone,
  required String libelle,
}) =>
    SizedBox(
      height: 52,
      child: FilledButton.icon(
        key: key,
        onPressed: busy ? null : onPressed,
        icon: busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : Icon(icone, size: 18),
        label: Text(busy ? 'Enregistrement…' : libelle,
            style: BsType.body(15, w: FontWeight.w700, color: Colors.white)),
      ),
    );

Widget _cadre(List<Widget> enfants) => Dialog(
      backgroundColor: BsColors.paper,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BsRadius.md)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: enfants,
            ),
          ),
        ),
      ),
    );

/// Prolonger le séjour de [room] : des nuits en plus, ou une date.
void showProlonger(BuildContext ctx, WidgetRef ref, Room room) {
  final departActuel = room.checkoutDate ?? DateTime.now();
  int enPlus = 1;
  DateTime nouveau() => departActuel.add(Duration(days: enPlus));
  bool busy = false;

  showDialog(
    context: ctx,
    builder: (_) => StatefulBuilder(builder: (context, setSt) {
      final dep = nouveau();
      return _cadre([
        Text('PROLONGER · CHAMBRE ${room.number}',
            style: BsType.eyebrow(color: BsColors.sky)),
        const SizedBox(height: 4),
        Text(
            '${room.currentGuest ?? 'Client'} · départ prévu le '
            '${_jjmm(departActuel)}',
            style: BsType.body(13, color: BsColors.slate)),
        const SizedBox(height: 16),
        Row(children: [
          Text('Nuits en plus', style: BsType.body(15, w: FontWeight.w700)),
          const Spacer(),
          IconButton.outlined(
            key: const Key('prolonger-moins'),
            onPressed: enPlus > 1 ? () => setSt(() => enPlus--) : null,
            icon: const Icon(Icons.remove),
          ),
          SizedBox(
            width: 48,
            child: Text('$enPlus',
                textAlign: TextAlign.center,
                style: BsType.mono(22, w: FontWeight.w800)),
          ),
          IconButton.outlined(
            key: const Key('prolonger-plus'),
            onPressed: () => setSt(() => enPlus++),
            icon: const Icon(Icons.add),
          ),
        ]),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            icon: const Icon(Icons.calendar_today, size: 14),
            onPressed: () async {
              final p = await showDatePicker(
                context: context,
                initialDate: dep,
                firstDate: departActuel.add(const Duration(days: 1)),
                lastDate: departActuel.add(const Duration(days: 365)),
              );
              if (p != null) {
                setSt(() => enPlus = DateTime(p.year, p.month, p.day)
                    .difference(DateTime(departActuel.year, departActuel.month,
                        departActuel.day))
                    .inDays
                    .clamp(1, 365));
              }
            },
            label: Text('Choisir une date',
                style: BsType.body(13, color: BsColors.slate)),
          ),
        ),
        const SizedBox(height: 12),
        _boutonPrincipal(
          key: const Key('prolonger-ok'),
          busy: busy,
          icone: Icons.more_time,
          libelle: 'Prolonger · nouveau départ le ${_jjmm(dep)}',
          onPressed: () async {
            setSt(() => busy = true);
            final ok = await _executer(
                'prolonger chambre ${room.number}',
                context,
                () => ref.read(roomsRepoProvider).prolonger(room.number, dep));
            if (ok && context.mounted) {
              Navigator.of(context).pop();
            } else {
              setSt(() => busy = false);
            }
          },
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Annuler'),
          ),
        ),
      ]);
    }),
  );
}

/// Changer [room] de chambre : vers une des chambres [libres].
void showChangerChambre(
    BuildContext ctx, WidgetRef ref, Room room, List<Room> libres) {
  final choix = [...libres]..sort((a, b) => a.number.compareTo(b.number));
  String? vers;
  bool busy = false;

  showDialog(
    context: ctx,
    builder: (_) => StatefulBuilder(builder: (context, setSt) {
      return _cadre([
        Text('CHANGER DE CHAMBRE · ${room.number}',
            style: BsType.eyebrow(color: BsColors.sky)),
        const SizedBox(height: 4),
        Text(room.currentGuest ?? 'Client',
            style: BsType.display(20, w: FontWeight.w700)),
        const SizedBox(height: 12),
        if (choix.isEmpty)
          Text('Aucune chambre libre pour le moment.',
              style: BsType.body(14, color: BsColors.slate))
        else ...[
          Text('Vers quelle chambre ?', style: BsType.eyebrow()),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final r in choix)
              ChoiceChip(
                key: Key('changer-vers-${r.number}'),
                label: Text(
                    '${r.number} · ${r.type} · ${montantHotelCourt(r.priceUsdCents)}'),
                selected: vers == r.number,
                onSelected: (_) => setSt(() => vers = r.number),
              ),
          ]),
          const SizedBox(height: 10),
          Text(
              "Le tarif de la nouvelle chambre s'applique à tout le séjour. "
              'Les consommations et la note suivent le client ; '
              'la chambre ${room.number} passe à nettoyer.',
              style: BsType.body(12, color: BsColors.slateSoft)),
          const SizedBox(height: 16),
          _boutonPrincipal(
            key: const Key('changer-ok'),
            busy: busy,
            icone: Icons.swap_horiz,
            libelle: vers == null
                ? 'Choisis une chambre'
                : 'Passer en chambre $vers',
            onPressed: vers == null
                ? null
                : () async {
                    setSt(() => busy = true);
                    final ok = await _executer(
                        'changer chambre ${room.number}',
                        context,
                        () => ref
                            .read(roomsRepoProvider)
                            .changerDeChambre(room.number, vers!));
                    if (ok && context.mounted) {
                      Navigator.of(context).pop();
                    } else {
                      setSt(() => busy = false);
                    }
                  },
          ),
        ],
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Annuler'),
          ),
        ),
      ]);
    }),
  );
}
