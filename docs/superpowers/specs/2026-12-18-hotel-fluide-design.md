# Hôtel fluide : tout depuis le plan des chambres

Date : 18 décembre 2026. Approuvé par Kenny (« oui vas-y, fais comme tu proposes »).

## Pourquoi

La réception doit pouvoir gérer toute sa journée sans se demander où aller.
Le 9 décembre, le plan est devenu « un toucher = l'action du moment ». Il
reste trois détours :

1. Un client qui a réservé s'installe depuis l'onglet Réservations
   (« Marquer l'arrivée »). Toucher sa chambre dans le plan crée un séjour
   neuf, sans lien avec la réservation : nom ressaisi, réservation restée
   « attendue ».
2. L'arrivée groupée est une fenêtre à part.
3. Prolonger un séjour ou changer de chambre n'existe pas dans le plan.

## Objectifs

- **Réservation → arrivée en un toucher.** Une chambre libre réservée pour
  aujourd'hui (ou en retard d'arrivée) montre le nom du client sur sa tuile.
  La toucher ouvre l'arrivée pré-remplie (nom, téléphone, date de départ,
  société, note de la réservation), et ne demande qu'une confirmation.
  Toutes les chambres de la réservation sont installées ensemble, et la
  réservation passe à « arrivée ». La logique est celle de « Marquer
  l'arrivée », mise en commun : l'onglet Réservations l'appelle aussi.
- **Une seule fenêtre d'arrivée.** Un lien « + Ajouter une chambre » dans
  l'arrivée simple propose les autres chambres libres. Avec plus d'une
  chambre, l'enregistrement passe par l'arrivée groupée existante. Le bouton
  « Arrivée groupée » en tête d'écran disparaît.
- **Prolonger** (menu d'une chambre occupée) : choisir le nombre de nuits
  en plus (+/−), ou une date. Met à jour la date de départ de la chambre et
  du séjour.
- **Changer de chambre** (menu d'une chambre occupée) : choisir une chambre
  libre. Le client, son séjour, ses consommations, sa société, sa note et
  son heure d'arrivée passent dans la nouvelle chambre. L'ancienne passe
  « à nettoyer ».
- **Onglet Réservations** : il sert à prendre et suivre les réservations.
  Le bouton « Marquer l'arrivée » y reste, branché sur la même logique.

## Non-objectifs

- Pas de changement de la facturation ni de la facture.
- Pas de nouvel écran. Pas de déplacement d'une seule chambre d'un groupe
  vers un autre groupe.

## Anti-objectifs

- Une opération acceptée sur un poste et refusée par le serveur sans que la
  réception le voie.
- Une réservation installée deux fois, ou une chambre occupée par deux
  clients.

## Contraintes

- **En ligne d'abord.** Toute modification d'une chambre passe par le
  serveur (`bs_chambres_operer`), qui fait foi. Prolonger et changer de
  chambre sont deux nouvelles opérations serveur, ajoutées par un script
  SQL (`sql/2026_12_prolonger_changer_chambre.sql`) qu'il faut passer dans
  Supabase.
- Tant que le script n'est pas passé, le serveur répond
  `OPERATION_INCONNUE` : l'app traite ce cas comme un serveur ancien
  (opération faite sur le poste, puis envoyée par le miroir), comme pour une
  fonction absente.
- Hors ligne : l'opération est faite sur le poste et mise au journal, comme
  les arrivées.

## Approches

1. **Retenue : tout dans le plan, avec deux nouvelles opérations serveur.**
   Même chemin que l'arrivée et le départ : verrou sur les chambres, refus
   clair (« chambre déjà occupée par X »), rejouable hors ligne.
2. Écarté : prolonger et changer de chambre seulement sur le poste, puis
   envoyer au miroir. Plus rapide à écrire, mais un autre poste pourrait
   installer un client dans la chambre « libérée » avant que le serveur le
   sache. C'est exactement ce que le chantier « En ligne d'abord » a fermé.
3. Écarté : une liste cliquable des arrivées dans le bandeau du jour. Cela
   garde deux endroits pour la même action, alors que le but est un seul.

## Décisions prises pour le constructeur (à corriger si besoin)

- **Tarif après un changement de chambre :** la nouvelle chambre et son
  tarif valent pour tout le séjour. Un tarif négocié suit le client. C'est
  la règle la plus simple, et c'est déjà ainsi que la facture se calcule
  (d'après la chambre au moment du départ).
- **Groupe :** changer de chambre déplace UNE chambre du groupe ; elle garde
  le même groupe. Prolonger s'applique à la chambre touchée seulement.
- **Réservation sur plusieurs chambres dont une n'est pas libre :** le
  serveur refuse, et le message dit quelle chambre bloque.
- **Tuile réservée :** nom du client en petit, avec une couleur d'attente.
  Toucher une chambre libre SANS réservation du jour garde l'arrivée simple.
