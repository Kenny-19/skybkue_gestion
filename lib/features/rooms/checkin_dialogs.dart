import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../widgets/refus.dart';
import '../../services/operations_service.dart';

import '../../core/user_error.dart';
import '../../core/discount.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import 'stay_helpers.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../core/devise.dart';

// L'arrivée d'un client, dans une ou plusieurs chambres.

/// L'arrivée d'un client : le nom, le nombre de nuits, « Enregistrer ».
///
/// Simplifiée en décembre 2026 (plaintes de la réception) : sept champs,
/// et un calendrier à ouvrir pour la date de départ. Le reste — société,
/// tarif négocié, note — est replié sous « Plus d'options ».
///
/// « + Ajouter une chambre » propose [autresLibres] : avec plus d'une
/// chambre, c'est une arrivée groupée (même nom, même départ, facture
/// commune). Elle avait sa propre fenêtre jusqu'au 18 décembre 2026.
void showCheckIn(BuildContext ctx, WidgetRef ref, Room room,
    {List<Room> autresLibres = const []}) {
  final guest = TextEditingController();
  final phone = TextEditingController();
  final note = TextEditingController();
  final aujourdHui = DateTime.now();
  final libres = [...autresLibres]
    ..sort((a, b) => a.number.compareTo(b.number));
  int nuits = 1;
  DateTime? departChoisi; // une date prise au calendrier
  Payer? payer;
  int? negotiated;
  bool plusDOptions = false;
  // Les chambres ajoutées à celle qu'on a touchée.
  final ajoutees = <String>{};
  bool montrerChambres = false;
  // Remise de groupe, en centièmes de % : avec plusieurs chambres, elle
  // remplace le tarif négocié d'une seule.
  int remiseGroupe = 0;
  // Le bouton se verrouille pendant l'enregistrement : un double clic
  // envoyait l'arrivée deux fois (2 décembre 2026).
  bool busy = false;

  DateTime depart() => departChoisi ?? aujourdHui.add(Duration(days: nuits));

  showDialog(
    context: ctx,
    builder: (_) => StatefulBuilder(builder: (context, setSt) {
      Future<void> enregistrer() async {
        if (busy || guest.text.trim().isEmpty) return;
        setSt(() => busy = true);
        final noteNette = note.text.trim().isEmpty ? null : note.text.trim();
        final groupe = [
          room,
          ...libres.where((r) => ajoutees.contains(r.number)),
        ];
        try {
          // 1. L'arrivée D'ABORD : le serveur peut la refuser (chambre
          //    prise sur un autre poste), et alors rien d'autre ne doit
          //    être compté.
          if (groupe.length > 1) {
            await ref.read(roomsRepoProvider).groupCheckIn(
                  numbers: groupe.map((r) => r.number).toList(),
                  guest: guest.text.trim(),
                  checkout: depart(),
                  note: noteNette,
                  payerId: payer?.id,
                  negotiatedPrices: remiseGroupe == 0
                      ? const {}
                      : {
                          for (final r in groupe)
                            r.number: usdVersFc(
                                _remise(r.priceUsdCents, remiseGroupe)),
                        },
                );
          } else {
            await ref.read(roomsRepoProvider).checkIn(
                  room.number,
                  guest.text.trim(),
                  depart(),
                  note: noteNette,
                  payerId: payer?.id,
                  negotiatedPriceCents: negotiated,
                );
          }
        } on OperationRefusee catch (e) {
          if (context.mounted) signalerRefus(context, e);
          setSt(() => busy = false);
          return;
        } catch (e, st) {
          signalerErreur(e, st, 'arrivée chambre ${room.number}');
          // Jamais un écran muet : le 2 décembre, une erreur ici ne
          // montrait rien, et la réception recommençait l'arrivée.
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                backgroundColor: BsColors.danger,
                content: Text(
                    e is StateError
                        ? e.message
                        : "L'arrivée n'a pas pu être enregistrée : $e",
                    style: BsType.body(13,
                        w: FontWeight.w600, color: Colors.white))));
          }
          setSt(() => busy = false);
          return;
        }
        // 2. Fidélité : trouve ou crée le client, puis compte cette visite.
        final clients = ref.read(clientsRepoProvider);
        final c = await clients.findOrCreate(
          fullName: guest.text.trim(),
          phone: phone.text.trim(),
        );
        // Une visite par chambre, comme l'arrivée groupée l'a toujours fait.
        for (var i = 0; i < groupe.length; i++) {
          await clients.recordVisit(c.id);
        }
        if (context.mounted) Navigator.of(context).pop();
      }

      final dep = depart();
      final nbChambres = 1 + ajoutees.length;
      final numeros = [
        room.number,
        ...libres.where((r) => ajoutees.contains(r.number)).map((r) => r.number),
      ];
      return Dialog(
        backgroundColor: BsColors.paper,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BsRadius.md)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 720),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      nbChambres > 1
                          ? 'ARRIVÉE · CHAMBRES ${numeros.join(', ')}'
                          : 'ARRIVÉE · CHAMBRE ${room.number}',
                      style: BsType.eyebrow(color: BsColors.sky)),
                  const SizedBox(height: 4),
                  Text(
                      '${room.type} · ${montantHotelCourt(room.priceUsdCents)}/nuit',
                      style: BsType.body(13, color: BsColors.slate)),
                  const SizedBox(height: 16),
                  ClientLookupField(
                    nameCtrl: guest,
                    phoneCtrl: phone,
                    autofocusName: true,
                  ),
                  const SizedBox(height: 16),
                  // Le nombre de nuits, au lieu d'un calendrier à ouvrir.
                  Row(children: [
                    Text('Nuits', style: BsType.body(15, w: FontWeight.w700)),
                    const Spacer(),
                    IconButton.outlined(
                      key: const Key('arrivee-moins'),
                      onPressed: nuits > 1
                          ? () => setSt(() {
                                nuits--;
                                departChoisi = null;
                              })
                          : null,
                      icon: const Icon(Icons.remove),
                    ),
                    SizedBox(
                      width: 48,
                      child: Text('$nuits',
                          key: const Key('arrivee-nuits'),
                          textAlign: TextAlign.center,
                          style: BsType.mono(22, w: FontWeight.w800)),
                    ),
                    IconButton.outlined(
                      key: const Key('arrivee-plus'),
                      onPressed: () => setSt(() {
                        nuits++;
                        departChoisi = null;
                      }),
                      icon: const Icon(Icons.add),
                    ),
                  ]),
                  // La date reste modifiable au calendrier, d'un clic.
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      icon: const Icon(Icons.calendar_today, size: 14),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: dep,
                          firstDate: aujourdHui,
                          lastDate: aujourdHui.add(const Duration(days: 365)),
                        );
                        if (picked != null) {
                          setSt(() {
                            departChoisi = picked;
                            nuits =
                                DateTime(picked.year, picked.month, picked.day)
                                    .difference(DateTime(aujourdHui.year,
                                        aujourdHui.month, aujourdHui.day))
                                    .inDays
                                    .clamp(1, 365);
                          });
                        }
                      },
                      label: Text(
                          'Départ le ${dep.day}/${dep.month}/${dep.year}',
                          style: BsType.body(13, color: BsColors.slate)),
                    ),
                  ),
                  // Plusieurs chambres pour le même client : ici, plus dans
                  // une fenêtre à part.
                  if (libres.isNotEmpty) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('arrivee-ajouter-chambre'),
                        icon: Icon(
                            montrerChambres ? Icons.expand_less : Icons.add,
                            size: 16),
                        onPressed: () =>
                            setSt(() => montrerChambres = !montrerChambres),
                        label: Text(
                            nbChambres > 1
                                ? '$nbChambres chambres pour ce client'
                                : 'Ajouter une chambre',
                            style: BsType.body(13, w: FontWeight.w600)),
                      ),
                    ),
                    if (montrerChambres)
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final r in libres)
                          FilterChip(
                            key: Key('arrivee-chambre-${r.number}'),
                            label: Text('${r.number} · ${r.type}'),
                            selected: ajoutees.contains(r.number),
                            onSelected: (on) => setSt(() {
                              if (on) {
                                ajoutees.add(r.number);
                              } else {
                                ajoutees.remove(r.number);
                              }
                            }),
                          ),
                      ]),
                  ],
                  const SizedBox(height: 4),
                  InkWell(
                    key: const Key('arrivee-plus-options'),
                    onTap: () => setSt(() => plusDOptions = !plusDOptions),
                    borderRadius: BorderRadius.circular(BsRadius.sm),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(children: [
                        Icon(
                            plusDOptions
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 18,
                            color: BsColors.slate),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                              "Plus d'options (société, tarif négocié, note)",
                              style: BsType.body(13,
                                  w: FontWeight.w600, color: BsColors.slate)),
                        ),
                        if (payer != null ||
                            negotiated != null ||
                            remiseGroupe > 0) ...[
                          const SizedBox(width: 8),
                          Icon(Icons.circle, size: 8, color: BsColors.sunrise),
                        ],
                      ]),
                    ),
                  ),
                  if (plusDOptions) ...[
                    const SizedBox(height: 8),
                    PayerPickerSection(
                      initial: payer,
                      onChanged: (p) => setSt(() => payer = p),
                    ),
                    const SizedBox(height: 12),
                    if (nbChambres == 1)
                      NegotiatedRateField(
                        listPriceCents: room.pricePerNightCents,
                        onChanged: (v) => setSt(() => negotiated = v),
                      )
                    else ...[
                      // Plusieurs chambres : la même remise sur chacune.
                      Text('REMISE SUR CHAQUE CHAMBRE (optionnel)',
                          style: BsType.eyebrow()),
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 4, children: [
                        ChoiceChip(
                          label: const Text('Tarif catalogue'),
                          selected: remiseGroupe == 0,
                          onSelected: (_) => setSt(() => remiseGroupe = 0),
                        ),
                        for (final p in Discount.quickPercents)
                          ChoiceChip(
                            label: Text('-${Discount.formatPercent(p)}'),
                            selected: remiseGroupe == p,
                            onSelected: (_) => setSt(() => remiseGroupe = p),
                          ),
                      ]),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: note,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Note (fiche chambre et rapport)',
                        hintText:
                            'Ex : petit-déj inclus, chambre calme, VIP, allergie…',
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  // Le bouton suit le champ du nom À CHAQUE frappe. Avant, il
                  // restait grisé après la saisie du nom : rien ne le
                  // redessinait, jusqu'à une autre action (le calendrier).
                  ListenableBuilder(
                    listenable: guest,
                    builder: (context, _) => SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        key: const Key('arrivee-enregistrer'),
                        onPressed: (busy || guest.text.trim().isEmpty)
                            ? null
                            : enregistrer,
                        icon: busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.login, size: 18),
                        label: Text(
                            busy
                                ? 'Enregistrement…'
                                : "Enregistrer l'arrivée · "
                                    "${nbChambres > 1 ? '$nbChambres chambres · ' : ''}"
                                    "$nuits nuit${nuits > 1 ? 's' : ''}",
                            // Blanc : sur le fond foncé (ou bleu, selon le
                            // thème) du bouton. Sans couleur, le texte
                            // prenait celle du fond et disparaissait.
                            style: BsType.body(15,
                                w: FontWeight.w700, color: Colors.white)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed:
                          busy ? null : () => Navigator.of(context).pop(),
                      child: const Text('Annuler'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }),
  );
}

/// Aperçu de la photo d'une chambre (fichier local OU URL http). Fallback
/// icône générique si vide/erreur.
/// Applique une remise en centièmes de pourcent à un montant.
///
/// Le calcul se fait sur les DOLLARS, pas sur les francs reconvertis :
/// une remise de 10 % sur $45 doit donner $40,50, pas $40,49 hérité d'un
/// aller-retour par les francs.
int _remise(int usdCents, int centiemesDePourcent) =>
    (usdCents * (10000 - centiemesDePourcent) / 10000).round();
