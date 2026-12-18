import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/cat_ui.dart';
import '../../data/database.dart';
import '../../core/temps.dart';
import '../../data/schema.dart';
import 'today_board.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../core/devise.dart';

// La carte d'une chambre dans le plan d'occupation, et l'aperçu de sa photo.

/// La tuile d'une chambre dans le plan d'occupation.
///
/// Simplifiée en décembre 2026 (plaintes de la réception) : les cartes
/// faisaient 280 px de haut — huit chambres visibles sur vingt-neuf — et
/// l'état y était dit trois fois. Désormais :
///   * une tuile compacte, tout l'hôtel tient à l'écran ;
///   * TOUCHER LA TUILE fait l'action du moment : libre → arrivée,
///     occupée → départ, à nettoyer → prête ;
///   * le reste (statut, éditer, supprimer) est dans le menu ⋮.
class RoomCard extends StatelessWidget {
  final Room room;
  final bool canManage;
  final VoidCallback onCheckIn;
  final VoidCallback onCheckOut;
  final ValueChanged<DbRoomStatus> onSetStatus;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  /// Le client attendu aujourd'hui sur cette chambre libre (réservation
  /// du jour) : la tuile l'annonce, et son action devient « Installer ».
  final String? attendu;

  /// Prolonger le séjour, changer de chambre : proposés dans le menu
  /// d'une chambre occupée seulement. Null : absents du menu.
  final VoidCallback? onProlonger;
  final VoidCallback? onChanger;
  const RoomCard({
    super.key,
    required this.room,
    this.attendu,
    this.onProlonger,
    this.onChanger,
    required this.canManage,
    required this.onCheckIn,
    required this.onCheckOut,
    required this.onSetStatus,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final overdue = isOverdue(room);
    final reservee = room.status == DbRoomStatus.libre && attendu != null;
    final couleur = overdue
        ? BsColors.danger
        : reservee
            ? BsColors.sunrise
            : room.status.color;
    final jour = DateFormat('d MMM', 'fr_FR');

    // L'action du moment, et ce que dit la tuile.
    final (VoidCallback? action, String? libelleAction) = switch (room.status) {
      DbRoomStatus.libre => (onCheckIn, reservee ? 'Installer' : 'Arrivée'),
      DbRoomStatus.occupee => (onCheckOut, 'Départ'),
      DbRoomStatus.nettoyage => (
          () => onSetStatus(DbRoomStatus.libre),
          'Marquer prête'
        ),
      DbRoomStatus.maintenance => (null, null),
    };
    final ligne1 = reservee
        ? 'Attendu : $attendu'
        : room.currentGuest ??
        '${room.type} · ${moneyUsdCourt(room.priceUsdCents)}';
    final ligne2 = switch (room.status) {
      DbRoomStatus.occupee when overdue && room.checkoutDate != null =>
        'en retard depuis le ${jour.format(aLubumbashi(room.checkoutDate!))}',
      DbRoomStatus.occupee when room.checkoutDate != null =>
        "jusqu'au ${jour.format(aLubumbashi(room.checkoutDate!))}",
      DbRoomStatus.occupee => 'occupée',
      DbRoomStatus.libre => reservee ? 'réservée aujourd\'hui' : 'libre',
      DbRoomStatus.nettoyage => 'à nettoyer',
      DbRoomStatus.maintenance => 'en maintenance',
    };

    return Material(
      color: BsColors.paper,
      borderRadius: BorderRadius.circular(BsRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('tuile-${room.number}'),
        onTap: action,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(BsRadius.md),
            border: Border.all(
                color: overdue ? BsColors.danger : BsColors.line,
                width: overdue ? 1.5 : 1),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 5, color: couleur),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Text(room.number,
                            style: BsType.display(22, w: FontWeight.w700)),
                        if (room.checkinNote != null &&
                            room.checkinNote!.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: room.checkinNote!,
                            child: Icon(Icons.sticky_note_2_outlined,
                                size: 14, color: BsColors.slate),
                          ),
                        ],
                        const Spacer(),
                        _Menu(
                          canManage: canManage,
                          onProlonger: room.status == DbRoomStatus.occupee
                              ? onProlonger
                              : null,
                          onChanger: room.status == DbRoomStatus.occupee
                              ? onChanger
                              : null,
                          onSetStatus: onSetStatus,
                          onEdit: onEdit,
                          onDelete: onDelete,
                        ),
                      ]),
                      Text(ligne1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BsType.body(13, w: FontWeight.w600)),
                      Text(ligne2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BsType.body(11,
                              w: overdue ? FontWeight.w700 : FontWeight.w500,
                              color:
                                  overdue ? BsColors.danger : BsColors.slate)),
                      const Spacer(),
                      if (libelleAction != null)
                        Row(children: [
                          Flexible(
                            child: Text(libelleAction,
                                overflow: TextOverflow.ellipsis,
                                style: BsType.body(12,
                                    w: FontWeight.w700, color: couleur)),
                          ),
                          Icon(Icons.chevron_right, size: 16, color: couleur),
                        ]),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Le menu ⋮ d'une tuile : changer le statut, éditer, supprimer.
class _Menu extends StatelessWidget {
  final bool canManage;
  final VoidCallback? onProlonger;
  final VoidCallback? onChanger;
  final ValueChanged<DbRoomStatus> onSetStatus;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _Menu({
    required this.canManage,
    this.onProlonger,
    this.onChanger,
    required this.onSetStatus,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: PopupMenuButton<String>(
        tooltip: 'Plus',
        padding: EdgeInsets.zero,
        icon: Icon(Icons.more_vert, size: 18, color: BsColors.slate),
        onSelected: (v) {
          if (v == '__prolonger') {
            onProlonger?.call();
          } else if (v == '__changer') {
            onChanger?.call();
          } else if (v == '__edit') {
            onEdit();
          } else if (v == '__delete') {
            onDelete();
          } else {
            onSetStatus(DbRoomStatus.values.firstWhere((s) => s.name == v));
          }
        },
        itemBuilder: (_) => [
          // Le séjour d'abord : c'est ce que la réception cherche ici.
          if (onProlonger != null)
            const PopupMenuItem(
                value: '__prolonger',
                child: Row(children: [
                  Icon(Icons.more_time, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: Text('Prolonger le séjour')),
                ])),
          if (onChanger != null)
            const PopupMenuItem(
                value: '__changer',
                child: Row(children: [
                  Icon(Icons.swap_horiz, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: Text('Changer de chambre')),
                ])),
          if (onProlonger != null || onChanger != null)
            const PopupMenuDivider(),
          for (final s in DbRoomStatus.values)
            PopupMenuItem(
              value: s.name,
              child: Row(children: [
                Container(
                    width: 8,
                    height: 8,
                    decoration:
                        BoxDecoration(color: s.color, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Flexible(child: Text('Statut : ${s.label}')),
              ]),
            ),
          if (canManage) ...[
            const PopupMenuDivider(),
            const PopupMenuItem(
                value: '__edit',
                child: Row(children: [
                  Icon(Icons.edit_outlined, size: 16),
                  SizedBox(width: 8),
                  Text('Éditer'),
                ])),
            PopupMenuItem(
                value: '__delete',
                child: Row(children: [
                  Icon(Icons.delete_outline, size: 16, color: BsColors.danger),
                  const SizedBox(width: 8),
                  Text('Supprimer', style: TextStyle(color: BsColors.danger)),
                ])),
          ],
        ],
      ),
    );
  }
}

/// Aperçu de la photo d'une chambre (fichier local OU URL http). Fallback
/// icône générique si vide/erreur.
class RoomImagePreview extends StatelessWidget {
  final String? path;

  /// Largeur maximale de DÉCODAGE, en pixels.
  ///
  /// Ce n'est pas la taille d'affichage : la photo reste entière et
  /// remplit son cadre. On limite seulement la résolution décodée en
  /// mémoire — une photo de 3000×2000 occupe ~24 Mo une fois décodée,
  /// et l'écran en affiche 19 d'un coup.
  ///
  /// 400 px suffit pour une carte de 260 px ; l'aperçu du formulaire,
  /// bien plus grand, demande davantage sous peine d'être flou.
  final int decodeWidth;

  const RoomImagePreview(
      {super.key, required this.path, this.decodeWidth = 400});

  @override
  Widget build(BuildContext context) {
    if (path == null || path!.isEmpty) {
      return Center(
        child: Icon(Icons.hotel_outlined, size: 30, color: BsColors.slateSoft),
      );
    }
    if (path!.startsWith('http')) {
      return Image.network(
        path!,
        fit: BoxFit.cover,
        cacheWidth: decodeWidth,
        errorBuilder: (_, __, ___) => Center(
            child: Icon(Icons.broken_image_outlined,
                size: 22, color: BsColors.slateSoft)),
      );
    }
    return Image.file(
      File(path!),
      fit: BoxFit.cover,
      cacheWidth: decodeWidth,
      errorBuilder: (_, __, ___) => Center(
          child: Icon(Icons.broken_image_outlined,
              size: 22, color: BsColors.slateSoft)),
    );
  }
}
