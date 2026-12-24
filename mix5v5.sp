#include <sourcemod>
#include <sdktools>
#include <cstrike>
#include <dbi>

#pragma semicolon 1
#pragma newdecls required

// ============================================================================
// VARIÁVEIS GLOBAIS
// ============================================================================
bool g_bIsReady[MAXPLAYERS + 1];
bool g_bMatchStarted = false;
bool g_bForceStarted = false;
int g_iReadyCount = 0;
int g_iCountdown = 3;

// Sistema de Transferência via Chat / Bind
int g_iTransferTarget[MAXPLAYERS + 1];

// Sistema de Bloqueio e Balanceamento de Equipe (apenas na sessão atual)
int g_iLockedTeam[MAXPLAYERS + 1];
bool g_bIgnoreTeamHook[MAXPLAYERS + 1];

// Sistema de Pause
bool g_bMatchPaused = false;
int g_iPauseVotes = 0;
int g_iUnpauseVotes = 0;
bool g_bPlayerVotedPause[MAXPLAYERS + 1];
bool g_bPlayerVotedUnpause[MAXPLAYERS + 1];
bool g_bPlayerUsedPauseLimit[MAXPLAYERS + 1];

// Sistema de Votação
int g_iVoteTarget = -1;
int g_iVotesYes = 0;
int g_iVotesTotal = 0;

// Sistema de Armas - 0 = Padrão, 1 = Armas/Alternativa
int g_iPrefM4[MAXPLAYERS + 1];
int g_iPrefPistolCT[MAXPLAYERS + 1];
int g_iPrefCZ[MAXPLAYERS + 1];
int g_iPrefDeagle[MAXPLAYERS + 1];

// Banco de Dados MySQL
Database g_db = null;

// HUD
Handle g_hHudSync;
Handle g_hHudTimer = null;

// ConVars Base
ConVar sm_mix_minplayers;
ConVar sm_mix_autostart;
ConVar sm_mix_votekick;
ConVar sm_mix_readyhud;
ConVar sm_mix_balance;

// ConVars Overtime e GOTV
ConVar sm_mix_overtime;
ConVar sm_mix_ot_rounds;
ConVar sm_mix_record_demo;
ConVar sm_mix_demo_prefix;

// Estado da Gravação GOTV no Servidor
bool g_bIsRecording = false;
int g_iDemoPart = 1;
char g_szCurrentDemoBase[128];

// ============================================================================
// INICIALIZAÇÃO
// ============================================================================
public Plugin myinfo = 
{
    name = "Mix Competitivo 5x5",
    author = "Erick deploy",
    description = "Sistema de Mix Competitivo 5x5 para CS:GO Legacy",
    version = "1.2",
    url = "https://steamcommunity.com/id/Erickdeployzin/"
};

public void OnPluginStart()
{
    LoadConfig();
    InitDatabase();

    // Comandos de Chat e Equipe
    AddCommandListener(Command_Say, "say");
    AddCommandListener(Command_Say, "say_team");
    AddCommandListener(Command_JoinTeam, "jointeam");
    AddCommandListener(Command_Spectate, "spectate");

    // Comandos de Jogador
    RegConsoleCmd("sm_ready", Cmd_Ready);
    RegConsoleCmd("sm_r", Cmd_Ready);
    RegConsoleCmd("sm_unready", Cmd_Unready);
    RegConsoleCmd("sm_ur", Cmd_Unready);
    RegConsoleCmd("sm_status", Cmd_Status);
    RegConsoleCmd("sm_guns", Cmd_Guns);
    RegConsoleCmd("sm_gun", Cmd_Guns);
    RegConsoleCmd("sm_m4", Cmd_Guns);
    RegConsoleCmd("sm_m4a4", Cmd_Guns);
    RegConsoleCmd("sm_m4a1s", Cmd_Guns);
    RegConsoleCmd("sm_m4a1", Cmd_Guns);
    RegConsoleCmd("sm_pause", Cmd_Pause);
    RegConsoleCmd("sm_unpause", Cmd_Unpause);
    RegConsoleCmd("sm_transfer", Cmd_TransferMoney);
    RegConsoleCmd("sm_darmoney", Cmd_TransferMoney);
    RegConsoleCmd("sm_pix", Cmd_TransferMoney);
    RegConsoleCmd("sm_money", Cmd_TransferMoney);
    RegConsoleCmd("sm_quicktransfer", Cmd_QuickTransfer);
    RegConsoleCmd("sm_jt", Cmd_QuickTransfer);
    
    // Comandos de Admin
    RegAdminCmd("sm_vk", Cmd_VoteKick, ADMFLAG_GENERIC, "Inicia votação para expulsar jogador");
    RegAdminCmd("sm_forceready", Cmd_ForceReady, ADMFLAG_GENERIC, "Força o início do Mix");
    RegAdminCmd("sm_fs", Cmd_ForceReady, ADMFLAG_GENERIC, "Força o início do Mix");
    RegAdminCmd("sm_fr", Cmd_ForceReady, ADMFLAG_GENERIC, "Força o início do Mix");

    // Eventos
    HookEvent("cs_win_panel_match", Event_MatchEnd);
    HookEvent("player_spawn", Event_PlayerSpawn);
    HookEvent("player_team", Event_PlayerTeam);
    HookEvent("round_end", Event_RoundEnd); 

    // Preparação do HUD
    g_hHudSync = CreateHudSynchronizer();
    g_hHudTimer = CreateTimer(1.0, Timer_UpdateHUD, _, TIMER_REPEAT);
}

public void OnMapStart()
{
    ResetMix();
    EnsureGOTVReady();
}

public void OnClientPutInServer(int client)
{
    g_iPrefM4[client] = 0;
    g_iPrefPistolCT[client] = 1; 
    g_iPrefCZ[client] = 0;       
    g_iPrefDeagle[client] = 0;   
    
    g_bPlayerUsedPauseLimit[client] = false;
    g_bPlayerVotedPause[client] = false;
    g_bPlayerVotedUnpause[client] = false;
    g_iTransferTarget[client] = 0;
    g_iLockedTeam[client] = 0;
    g_bIgnoreTeamHook[client] = false;

    // Se o bot GOTV reconectou durante uma gravação ativa, retoma a gravação no servidor
    if (IsClientSourceTV(client) && g_bMatchStarted && g_bIsRecording)
    {
        CreateTimer(0.5, Timer_ResumeServerDemo, _, TIMER_FLAG_NO_MAPCHANGE);
    }

    LoadPlayerPrefs(client);
}

public void OnClientDisconnect(int client)
{
    // Se o bot GOTV cair ou for kickado durante a partida, recria e continua gravando no servidor
    if (IsClientSourceTV(client))
    {
        if (g_bMatchStarted && g_bIsRecording)
        {
            g_iDemoPart++;
            LogMessage("[Mix] Bot GOTV desconectou! Reativando GOTV no servidor para continuar gravação (Parte %d)...", g_iDemoPart);
            CreateTimer(0.5, Timer_RecoverGOTVBot, _, TIMER_FLAG_NO_MAPCHANGE);
        }
        return;
    }

    if (g_bIsReady[client])
    {
        g_bIsReady[client] = false;
        g_iReadyCount--;
    }
    
    if (g_bPlayerVotedPause[client])
    {
        g_bPlayerVotedPause[client] = false;
        g_iPauseVotes--;
    }

    if (g_bPlayerVotedUnpause[client])
    {
        g_bPlayerVotedUnpause[client] = false;
        g_iUnpauseVotes--;
    }

    g_bPlayerUsedPauseLimit[client] = false;
    g_iTransferTarget[client] = 0;
    g_iLockedTeam[client] = 0;
    g_bIgnoreTeamHook[client] = false;

    if (!g_bMatchStarted)
    {
        CreateTimer(0.1, Timer_CheckAutoStart);
    }
}

// ============================================================================
// FUNÇÕES AUXILIARES DE TRAVA E BALANCEAMENTO DE TIME
// ============================================================================
void LockPlayerTeam(int client, int team)
{
    if (!client || !IsClientInGame(client) || IsFakeClient(client) || IsClientSourceTV(client)) return;
    if (team != CS_TEAM_T && team != CS_TEAM_CT) return;

    g_iLockedTeam[client] = team;
}

int GetTeamHumanCount(int team)
{
    int count = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i) && !IsClientSourceTV(i) && GetClientTeam(i) == team)
        {
            count++;
        }
    }
    return count;
}

void SetClientTeamSafe(int client, int team)
{
    if (!client || !IsClientInGame(client)) return;
    g_bIgnoreTeamHook[client] = true;
    ChangeClientTeam(client, team);
    CreateTimer(0.1, Timer_ResetIgnoreTeamHook, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ResetIgnoreTeamHook(Handle timer, any userid)
{
    int client = GetClientOfUserId(userid);
    if (client && IsClientInGame(client))
    {
        g_bIgnoreTeamHook[client] = false;
    }
    return Plugin_Stop;
}

public Action Event_PlayerTeam(Handle event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(GetEventInt(event, "userid"));
    if (!client || !IsClientInGame(client) || IsFakeClient(client) || IsClientSourceTV(client)) return Plugin_Continue;
    if (g_bIgnoreTeamHook[client]) return Plugin_Continue;

    int newTeam = GetEventInt(event, "team");
    if (newTeam != CS_TEAM_T && newTeam != CS_TEAM_CT) return Plugin_Continue;

    // Se o jogador já estava travado e o motor do jogo trocou (ex: halftime do competitivo),
    // atualiza a trava para o novo lado em vez de puxar o jogador de volta.
    if (g_iLockedTeam[client] == CS_TEAM_T || g_iLockedTeam[client] == CS_TEAM_CT)
    {
        if (newTeam != g_iLockedTeam[client])
        {
            g_iLockedTeam[client] = newTeam;
        }
        return Plugin_Continue;
    }

    // Primeira entrada via autojoin do servidor sem passar pelo comando jointeam
    int ctCount = GetTeamHumanCount(CS_TEAM_CT);
    int tCount = GetTeamHumanCount(CS_TEAM_T);

    if (sm_mix_balance.BoolValue)
    {
        int newTeamCount = (newTeam == CS_TEAM_CT) ? ctCount : tCount;
        int otherTeam = (newTeam == CS_TEAM_CT) ? CS_TEAM_T : CS_TEAM_CT;
        int otherCount = (otherTeam == CS_TEAM_CT) ? ctCount : tCount;

        if (newTeamCount - otherCount >= 2 && otherCount < 5)
        {
            LockPlayerTeam(client, otherTeam);
            SetClientTeamSafe(client, otherTeam);
            return Plugin_Continue;
        }
    }

    LockPlayerTeam(client, newTeam);
    return Plugin_Continue;
}

// ============================================================================
// GERENCIAMENTO DO BOT GOTV NO SERVIDOR (SEM DELAY E COM FAILOVER)
// ============================================================================
void EnsureGOTVReady()
{
    ServerCommand("tv_enable 1");
    ServerCommand("tv_autorecord 0");
    ServerCommand("tv_delay 0");
    ServerCommand("tv_snapshotrate 32");
    ServerCommand("tv_maxclients 0");
}

int GetGOTVBotClient()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && IsClientSourceTV(i))
        {
            return i;
        }
    }
    return 0;
}

public Action Timer_RecoverGOTVBot(Handle timer)
{
    if (!g_bMatchStarted || !g_bIsRecording) return Plugin_Stop;

    EnsureGOTVReady();
    if (GetGOTVBotClient() == 0)
    {
        ServerCommand("tv_enable 0");
        CreateTimer(0.2, Timer_ReenableGOTV, _, TIMER_FLAG_NO_MAPCHANGE);
    }
    else
    {
        StartServerDemoRecording();
    }
    return Plugin_Stop;
}

public Action Timer_ReenableGOTV(Handle timer)
{
    if (!g_bMatchStarted || !g_bIsRecording) return Plugin_Stop;
    EnsureGOTVReady();
    CreateTimer(1.0, Timer_ResumeServerDemo, _, TIMER_FLAG_NO_MAPCHANGE);
    return Plugin_Stop;
}

public Action Timer_ResumeServerDemo(Handle timer)
{
    if (g_bMatchStarted && g_bIsRecording)
    {
        StartServerDemoRecording();
    }
    return Plugin_Stop;
}

void StartServerDemoRecording()
{
    char fileName[160];
    if (g_iDemoPart == 1)
    {
        strcopy(fileName, sizeof(fileName), g_szCurrentDemoBase);
    }
    else
    {
        Format(fileName, sizeof(fileName), "%s_part%d", g_szCurrentDemoBase, g_iDemoPart);
    }

    ServerCommand("tv_record \"%s\"", fileName);
    LogMessage("[Mix] Gravação no servidor iniciada: %s.dem", fileName);
}

// ============================================================================
// CONEXÃO COM BANCO DE DADOS MYSQL
// ============================================================================
void InitDatabase()
{
    if (SQL_CheckConfig("mix_guns")) {
        Database.Connect(SQL_OnConnect, "mix_guns");
    } else {
        Database.Connect(SQL_OnConnect, "default");
    }
}

public void SQL_OnConnect(Database db, const char[] error, any data)
{
    if (db == null)
    {
        LogError("Erro ao conectar ao banco de dados MySQL para armas: %s", error);
        return;
    }

    g_db = db;
    
    char query[512];
    Format(query, sizeof(query), "CREATE TABLE IF NOT EXISTS mix_guns_prefs (authid VARCHAR(32) PRIMARY KEY, m4 INT, pistolct INT, cz INT, deagle INT)");
    g_db.Query(SQL_OnTableCreated, query);
}

public void SQL_OnTableCreated(Database db, DBResultSet results, const char[] error, any data)
{
    if (results == null) LogError("Erro ao criar a tabela mix_guns_prefs: %s", error);
}

void LoadPlayerPrefs(int client)
{
    if (g_db == null || IsFakeClient(client)) return;
    
    char authid[32];
    if (GetClientAuthId(client, AuthId_Steam2, authid, sizeof(authid)))
    {
        char query[256];
        Format(query, sizeof(query), "SELECT m4, pistolct, cz, deagle FROM mix_guns_prefs WHERE authid = '%s'", authid);
        g_db.Query(SQL_OnLoadPrefs, query, GetClientUserId(client));
    }
}

public void SQL_OnLoadPrefs(Database db, DBResultSet results, const char[] error, any data)
{
    if (results == null) return;
    int client = GetClientOfUserId(data);
    
    if (client && IsClientInGame(client))
    {
        if (results.FetchRow())
        {
            g_iPrefM4[client] = results.FetchInt(0);
            g_iPrefPistolCT[client] = results.FetchInt(1);
            g_iPrefCZ[client] = results.FetchInt(2);
            g_iPrefDeagle[client] = results.FetchInt(3);
        }
    }
}

void SavePlayerPrefs(int client)
{
    if (g_db == null || IsFakeClient(client)) return;
    
    char authid[32];
    if (GetClientAuthId(client, AuthId_Steam2, authid, sizeof(authid)))
    {
        char query[512];
        Format(query, sizeof(query), 
            "INSERT INTO mix_guns_prefs (authid, m4, pistolct, cz, deagle) VALUES ('%s', %d, %d, %d, %d) " ...
            "ON DUPLICATE KEY UPDATE m4 = %d, pistolct = %d, cz = %d, deagle = %d",
            authid, g_iPrefM4[client], g_iPrefPistolCT[client], g_iPrefCZ[client], g_iPrefDeagle[client],
            g_iPrefM4[client], g_iPrefPistolCT[client], g_iPrefCZ[client], g_iPrefDeagle[client]);
            
        g_db.Query(SQL_OnSavePrefs, query);
    }
}

public void SQL_OnSavePrefs(Database db, DBResultSet results, const char[] error, any data)
{
    if (results == null) LogError("Erro ao salvar preferencias no MySQL: %s", error);
}

// ============================================================================
// TRANSFERÊNCIA DE DINHEIRO (MENU + BIND NA TECLA J)
// ============================================================================
public Action Cmd_TransferMoney(int client, int args)
{
    if (!client || !IsClientInGame(client) || !IsPlayerAlive(client)) return Plugin_Handled;
    ShowTransferMenu(client);
    return Plugin_Handled;
}

public Action Cmd_QuickTransfer(int client, int args)
{
    if (!client || !IsClientInGame(client) || !IsPlayerAlive(client)) return Plugin_Handled;

    int target = GetClientAimTarget(client, false);
    if (target > 0 && IsClientInGame(target) && IsPlayerAlive(target) && target != client && GetClientTeam(target) == GetClientTeam(client))
    {
        g_iTransferTarget[client] = GetClientUserId(target);
        PrintToChat(client, " \x01\x04[Mix]\x01 Alvo: \x03%N\x01. Digite no chat a quantidade de dinheiro que deseja transferir (ou 'cancelar'):", target);
    }
    else
    {
        PrintToChat(client, " \x01\x04[Mix]\x01 Você precisa estar olhando para um colega de equipe vivo.");
    }
    return Plugin_Handled;
}

void ShowTransferMenu(int client)
{
    Menu menu = new Menu(Handler_TransferMenu);
    menu.SetTitle("Transferir Dinheiro para Colega\n \n");

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i) && i != client && GetClientTeam(i) == GetClientTeam(client))
        {
            char userIdStr[12], name[MAX_NAME_LENGTH];
            IntToString(GetClientUserId(i), userIdStr, sizeof(userIdStr));
            GetClientName(i, name, sizeof(name));
            menu.AddItem(userIdStr, name);
        }
    }
    menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_TransferMenu(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        int client = param1;
        char info[12];
        menu.GetItem(param2, info, sizeof(info));
        int target = GetClientOfUserId(StringToInt(info));

        if (target && IsClientInGame(target))
        {
            g_iTransferTarget[client] = GetClientUserId(target);
            PrintToChat(client, " \x01\x04[Mix]\x01 Digite no chat a quantidade de dinheiro para \x03%N\x01 (ou 'cancelar'):", target);
        }
    }
    else if (action == MenuAction_End) delete menu;
    return 0;
}

// ============================================================================
// SISTEMA DE ARMAS E COMPRA
// ============================================================================
void ShowGunsMenu(int client)
{
    Menu menu = new Menu(Handler_GunsMenu);
    menu.SetTitle("Configuração de Armas\n \n");

    char buffer[64];
    Format(buffer, sizeof(buffer), "Rifle CT: %s", g_iPrefM4[client] ? "M4A1-S" : "M4A4");
    menu.AddItem("m4", buffer);

    Format(buffer, sizeof(buffer), "Pistola CT: %s", g_iPrefPistolCT[client] ? "USP-S" : "P2000");
    menu.AddItem("pistolct", buffer);

    Format(buffer, sizeof(buffer), "Pistola T/CT: %s", g_iPrefCZ[client] ? "CZ75-Auto" : "Tec-9 / Five-SeveN");
    menu.AddItem("cz", buffer);

    Format(buffer, sizeof(buffer), "Pistola Pesada: %s", g_iPrefDeagle[client] ? "R8 Revolver" : "Desert Eagle");
    menu.AddItem("deagle", buffer);

    menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_GunsMenu(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        int client = param1;
        char info[32];
        menu.GetItem(param2, info, sizeof(info));

        if (StrEqual(info, "m4")) g_iPrefM4[client] = !g_iPrefM4[client];
        else if (StrEqual(info, "pistolct")) g_iPrefPistolCT[client] = !g_iPrefPistolCT[client];
        else if (StrEqual(info, "cz")) g_iPrefCZ[client] = !g_iPrefCZ[client];
        else if (StrEqual(info, "deagle")) g_iPrefDeagle[client] = !g_iPrefDeagle[client];

        SavePlayerPrefs(client); 
        ShowGunsMenu(client);
    }
    else if (action == MenuAction_End) delete menu;
    return 0;
}

public Action Event_PlayerSpawn(Handle event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(GetEventInt(event, "userid"));
    if (client && IsClientInGame(client) && IsPlayerAlive(client))
    {
        CreateTimer(0.1, Timer_CheckSpawnWeapons, GetClientUserId(client));
    }
    return Plugin_Continue;
}

public Action Timer_CheckSpawnWeapons(Handle timer, any userid)
{
    int client = GetClientOfUserId(userid);
    if (client && IsClientInGame(client) && IsPlayerAlive(client))
    {
        if (GetClientTeam(client) == CS_TEAM_CT && g_iPrefPistolCT[client] == 1)
        {
            int weapon = GetPlayerWeaponSlot(client, CS_SLOT_SECONDARY);
            if (weapon != -1)
            {
                char classname[64];
                GetEdictClassname(weapon, classname, sizeof(classname));
                
                if (StrEqual(classname, "weapon_hkp2000"))
                {
                    RemovePlayerItem(client, weapon);
                    RemoveEdict(weapon);
                    GivePlayerItem(client, "weapon_usp_silencer");
                }
            }
        }
    }
    return Plugin_Continue;
}

public Action CS_OnBuyCommand(int client, const char[] weapon)
{
    if (!IsPlayerAlive(client)) return Plugin_Continue;

    int team = GetClientTeam(client);
    
    if (StrEqual(weapon, "m4a1") && team == CS_TEAM_CT && g_iPrefM4[client] == 1)
    {
        PerformCustomBuy(client, 2900, "weapon_m4a1_silencer", CS_SLOT_PRIMARY);
        return Plugin_Handled;
    }
    if (StrEqual(weapon, "hkp2000") && team == CS_TEAM_CT && g_iPrefPistolCT[client] == 1)
    {
        PerformCustomBuy(client, 200, "weapon_usp_silencer", CS_SLOT_SECONDARY);
        return Plugin_Handled;
    }
    if ((StrEqual(weapon, "tec9") || StrEqual(weapon, "fiveseven")) && g_iPrefCZ[client] == 1)
    {
        PerformCustomBuy(client, 500, "weapon_cz75a", CS_SLOT_SECONDARY);
        return Plugin_Handled;
    }
    if (StrEqual(weapon, "deagle") && g_iPrefDeagle[client] == 1)
    {
        PerformCustomBuy(client, 600, "weapon_revolver", CS_SLOT_SECONDARY);
        return Plugin_Handled;
    }

    return Plugin_Continue;
}

void PerformCustomBuy(int client, int cost, const char[] weaponClass, int slot)
{
    int money = GetEntProp(client, Prop_Send, "m_iAccount");
    if (money >= cost)
    {
        int currentWeapon = GetPlayerWeaponSlot(client, slot);
        if (currentWeapon != -1) CS_DropWeapon(client, currentWeapon, true, false);
        
        SetEntProp(client, Prop_Send, "m_iAccount", money - cost);
        GivePlayerItem(client, weaponClass);
    }
    else PrintCenterText(client, "Dinheiro insuficiente!");
}

// ============================================================================
// LÓGICA DO MIX & BALANCEAMENTO RIGOROSO
// ============================================================================
void LoadConfig()
{
    sm_mix_minplayers = CreateConVar("sm_mix_minplayers", "10", "Minimo padrao de jogadores");
    sm_mix_autostart = CreateConVar("sm_mix_autostart", "1", "Inicia automaticamente");
    sm_mix_votekick = CreateConVar("sm_mix_votekick", "1", "Permite votacao para kickar");
    sm_mix_readyhud = CreateConVar("sm_mix_readyhud", "1", "Mostra o HUD de ready");
    sm_mix_balance = CreateConVar("sm_mix_balance", "1", "Balanceia automaticamente apenas se diferenca >= 2");
    
    sm_mix_overtime = CreateConVar("sm_mix_overtime", "1", "Ativa o Overtime em caso de empate");
    sm_mix_ot_rounds = CreateConVar("sm_mix_ot_rounds", "5", "Maximo de rounds por half no Overtime");
    sm_mix_record_demo = CreateConVar("sm_mix_record_demo", "1", "Gravar demo GOTV automaticamente no servidor");
    sm_mix_demo_prefix = CreateConVar("sm_mix_demo_prefix", "mix5v5_", "Prefixo do arquivo da demo GOTV");

    AutoExecConfig(true, "mix5v5", "sourcemod");
}

int GetActivePlayerCount()
{
    int count = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i) && !IsClientSourceTV(i)) count++;
    }
    return count;
}

int GetRequiredPlayers()
{
    int active = GetActivePlayerCount();
    int required = sm_mix_minplayers.IntValue;
    if (active >= 2 && active < required) required = active;
    return required;
}

void ShowReadyHUD()
{
    if (!sm_mix_readyhud.BoolValue) return;

    int required = GetRequiredPlayers();
    char hintText[256];
    Format(hintText, sizeof(hintText), "Digite .ready para se preparar (%d/%d).\nUse .guns para ajustar armas.", g_iReadyCount, required);

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i)) PrintHintText(i, hintText);
    }
}

void StartMix()
{
    if (g_bMatchStarted) return;
    g_bMatchStarted = true;
    
    LogMessage("Partida iniciada.");
    ServerCommand("bot_quota 0");
    ServerCommand("mp_autoteambalance 0");
    ServerCommand("mp_limitteams 0");
    ServerCommand("mp_maxrounds 30");

    // Só move alguém se houver diferença de 2 ou mais jogadores entre os times
    if (sm_mix_balance.BoolValue)
    {
        AutoBalanceTeams(true);
    }
    
    g_iCountdown = 3;
    CreateTimer(1.0, Timer_Countdown, _, TIMER_REPEAT);
}

void AutoBalanceTeams(bool announce)
{
    if (!sm_mix_balance.BoolValue) return;

    int ctPlayers[MAXPLAYERS + 1];
    int tPlayers[MAXPLAYERS + 1];
    int ctCount = 0;
    int tCount = 0;

    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i) && !IsClientSourceTV(i)) {
            int team = GetClientTeam(i);
            if (team == CS_TEAM_CT) ctPlayers[ctCount++] = i;
            else if (team == CS_TEAM_T) tPlayers[tCount++] = i;
        }
    }

    int diff = ctCount - tCount;
    int absDiff = diff > 0 ? diff : -diff;

    // Em 3v3, 4v4, 5v5 (ou 4v3 / 5v4), absDiff < 2 e ninguém é movido
    if (absDiff >= 2) {
        int toMove = absDiff / 2; 
        int largerTeam = diff > 0 ? CS_TEAM_CT : CS_TEAM_T;
        int smallerTeam = diff > 0 ? CS_TEAM_T : CS_TEAM_CT;

        int largerArray[MAXPLAYERS + 1];
        int largerCount = 0;

        if (largerTeam == CS_TEAM_CT) {
            for (int i = 0; i < ctCount; i++) largerArray[largerCount++] = ctPlayers[i];
        } else {
            for (int i = 0; i < tCount; i++) largerArray[largerCount++] = tPlayers[i];
        }

        for (int i = largerCount - 1; i > 0; i--) {
            int j = GetRandomInt(0, i);
            int temp = largerArray[i];
            largerArray[i] = largerArray[j];
            largerArray[j] = temp;
        }

        for (int i = 0; i < toMove; i++) {
            int target = largerArray[i];
            LockPlayerTeam(target, smallerTeam);
            SetClientTeamSafe(target, smallerTeam);
            if (announce)
            {
                //PrintToChatAllMix("{green}[Mix]{default} %N foi movido para o time %s para balancear a partida.", target, smallerTeam == CS_TEAM_CT ? "CT" : "TR");
            }
        }
    }
}

public Action Event_RoundEnd(Handle event, const char[] name, bool dontBroadcast)
{
    // Impede rodar balanceamento no último round quando a partida acaba
    if (g_bMatchStarted && sm_mix_balance.BoolValue && GameRules_GetProp("m_bWarmupPeriod") == 0)
    {
        AutoBalanceTeams(true);
    }
    return Plugin_Continue;
}

void CheckAutoStart()
{
    if (g_bMatchStarted || !sm_mix_autostart.BoolValue) return;
    int required = GetRequiredPlayers();
    if (g_iReadyCount >= required && g_iReadyCount >= 2) StartMix();
}

public Action Timer_CheckAutoStart(Handle timer)
{
    CheckAutoStart();
    return Plugin_Stop;
}

void PlayerReady(int client)
{
    if (g_bMatchStarted) return;
    int team = GetClientTeam(client);
    if (team != CS_TEAM_T && team != CS_TEAM_CT)
    {
        //PrintToChat(client, " \x01\x04[Mix]\x01 Entre em um time (CT ou TR) antes de digitar .ready!");
        return;
    }

    if (g_bIsReady[client])
    {
        PrintToChat(client, " \x01\x04[Mix]\x01 Você já está pronto!");
        return;
    }

    g_bIsReady[client] = true;
    g_iReadyCount++;
    PrintToChatAllMix("{green}[Mix]{default} %N está pronto (%d/%d).", client, g_iReadyCount, GetRequiredPlayers());
    CheckAutoStart();
}

void PlayerUnready(int client)
{
    if (g_bMatchStarted) return;
    if (!g_bIsReady[client]) return;

    g_bIsReady[client] = false;
    g_iReadyCount--;
    PrintToChatAllMix("{green}[Mix]{default} %N não está mais pronto.", client);
}

void ForceReady(int client)
{
    if (g_bMatchStarted) return;
    g_bForceStarted = true;
    StartMix();
}

void ResetMix()
{
    g_bMatchStarted = false;
    g_bForceStarted = false; 
    g_iReadyCount = 0;
    g_bMatchPaused = false;
    g_iPauseVotes = 0;
    g_iUnpauseVotes = 0;
    g_bIsRecording = false;
    g_iDemoPart = 1;
    g_szCurrentDemoBase[0] = '\0';
    
    for (int i = 1; i <= MaxClients; i++) 
    {
        g_bIsReady[i] = false;
        g_bPlayerVotedPause[i] = false;
        g_bPlayerVotedUnpause[i] = false;
        g_bPlayerUsedPauseLimit[i] = false;
        g_iTransferTarget[i] = 0;
        g_iLockedTeam[i] = 0;
        g_bIgnoreTeamHook[i] = false;
    }

    ServerCommand("mp_autoteambalance 0");
    ServerCommand("mp_limitteams 0");
    ServerCommand("mp_warmuptime 86400");
    ServerCommand("mp_warmup_pausetimer 1");
    ServerCommand("mp_do_warmup_period 1");
    ServerCommand("mp_maxmoney 16000");
    ServerCommand("mp_startmoney 16000");
    ServerCommand("mp_buytime 9999");
    ServerCommand("mp_respawn_on_death_ct 1");
    ServerCommand("mp_respawn_on_death_t 1");
    ServerCommand("sv_allow_votes 0");
    ServerCommand("mp_warmup_start");
}

void FinishMatch()
{
    g_bMatchStarted = false;

    if (g_bIsRecording)
    {
        g_bIsRecording = false;
        // Atrasa 2.0s para evitar o congelamento de 3s durante o cs_win_panel_match
        CreateTimer(2.0, Timer_StopGOTVAsync, _, TIMER_FLAG_NO_MAPCHANGE);
    }
}

public Action Timer_StopGOTVAsync(Handle timer)
{
    ServerCommand("tv_stoprecord");
    LogMessage("[Mix] Gravação GOTV finalizada no servidor sem travamento.");
    return Plugin_Stop;
}

// ============================================================================
// PAUSE / UNPAUSE
// ============================================================================
void HandlePause(int client)
{
    if (!g_bMatchStarted || g_bMatchPaused) return;

    if (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
    {
        TriggerPause(client);
    }
    else
    {
        if (g_bPlayerUsedPauseLimit[client])
        {
            PrintToChat(client, " \x01\x04[Mix]\x01 Partida não será mais pausada.");
            return;
        }
        if (g_bPlayerVotedPause[client])
        {
            PrintToChat(client, " \x01\x04[Mix]\x01 Você já votou para pausar.");
            return;
        }

        g_bPlayerVotedPause[client] = true;
        g_bPlayerUsedPauseLimit[client] = true;
        g_iPauseVotes++;

        PrintToChatAllMix("{green}[Mix]{default} %N votou para pausar (%d/3).", client, g_iPauseVotes);
        if (g_iPauseVotes >= 3) TriggerPause(0);
    }
}

void TriggerPause(int admin)
{
    g_bMatchPaused = true;
    ServerCommand("mp_pause_match");
    if (admin > 0) PrintToChatAllMix("{green}[Mix]{default} %N pausou a partida.", admin);
    else PrintToChatAllMix("{green}[Mix]{default} Partida pausada.");
}

void HandleUnpause(int client)
{
    if (!g_bMatchStarted || !g_bMatchPaused) return;

    if (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
    {
        TriggerUnpause(client);
    }
    else
    {
        if (g_bPlayerVotedUnpause[client])
        {
            PrintToChat(client, " \x01\x04[Mix]\x01 Já votou para despausar.");
            return;
        }

        g_bPlayerVotedUnpause[client] = true;
        g_iUnpauseVotes++;

        PrintToChatAllMix("{green}[Mix]{default} %N votou para despausar (%d/3).", client, g_iUnpauseVotes);
        if (g_iUnpauseVotes >= 3) TriggerUnpause(0);
    }
}

void TriggerUnpause(int admin)
{
    g_bMatchPaused = false;
    ServerCommand("mp_unpause_match");
    if (admin > 0) PrintToChatAllMix("{green}[Mix]{default} %N despausou.", admin);
    else PrintToChatAllMix("{green}[Mix]{default} Partida despausada.");
}

// ============================================================================
// COMANDOS DE CHAT E LISTENERS
// ============================================================================
public Action Command_Say(int client, const char[] command, int argc)
{
    if (!client || !IsClientInGame(client)) return Plugin_Continue;

    char text[192];
    GetCmdArgString(text, sizeof(text));
    StripQuotes(text);

    // Tratamento de Transferência de Dinheiro via Digitação no Chat
    if (g_iTransferTarget[client] > 0)
    {
        if (StrEqual(text, "cancelar", false) || StrEqual(text, "cancel", false))
        {
            g_iTransferTarget[client] = 0;
            PrintToChat(client, " \x01\x04[Mix]\x01 Transferência cancelada.");
            return Plugin_Handled;
        }

        int amount = StringToInt(text);
        int target = GetClientOfUserId(g_iTransferTarget[client]);
        g_iTransferTarget[client] = 0;

        if (target && IsClientInGame(target))
        {
            if (amount > 0)
            {
                int senderMoney = GetEntProp(client, Prop_Send, "m_iAccount");
                if (senderMoney >= amount)
                {
                    int targetMoney = GetEntProp(target, Prop_Send, "m_iAccount");
                    SetEntProp(client, Prop_Send, "m_iAccount", senderMoney - amount);
                    SetEntProp(target, Prop_Send, "m_iAccount", targetMoney + amount);
                    PrintToChat(client, " \x01\x04[Mix]\x01 Transferiu $%d para %N.", amount, target);
                    PrintToChat(target, " \x01\x04[Mix]\x01 Recebeu $%d de %N.", amount, client);
                }
                else
                {
                    PrintToChat(client, " \x01\x04[Mix]\x01 Dinheiro insuficiente para a transferência.");
                }
            }
            else
            {
                PrintToChat(client, " \x01\x04[Mix]\x01 Valor inválido.");
            }
        }
        else
        {
            PrintToChat(client, " \x01\x04[Mix]\x01 O jogador alvo não está mais no jogo.");
        }
        return Plugin_Handled;
    }

    if (StrEqual(text, ".ready", false) || StrEqual(text, ".r", false)) {
        PlayerReady(client);
        return Plugin_Handled;
    }
    else if (StrEqual(text, ".unready", false) || StrEqual(text, ".ur", false)) {
        PlayerUnready(client);
        return Plugin_Handled;
    }
    else if (StrEqual(text, ".guns", false) || StrEqual(text, ".m4", false)) {
        ShowGunsMenu(client);
        return Plugin_Handled;
    }
    else if (StrEqual(text, ".pause", false) || StrEqual(text, "!pause", false)) {
        HandlePause(client);
        return Plugin_Handled;
    }
    else if (StrEqual(text, ".unpause", false) || StrEqual(text, "!unpause", false)) {
        HandleUnpause(client);
        return Plugin_Handled;
    }

    return Plugin_Continue;
}

public Action Command_Spectate(int client, const char[] command, int argc)
{
    if (!client || !IsClientInGame(client) || IsFakeClient(client)) return Plugin_Continue;

    if (g_iLockedTeam[client] == CS_TEAM_T || g_iLockedTeam[client] == CS_TEAM_CT || g_bMatchStarted)
    {
        return Plugin_Handled;
    }
    return Plugin_Continue;
}

public Action Command_JoinTeam(int client, const char[] command, int argc)
{
    if (!client || !IsClientInGame(client) || IsFakeClient(client)) return Plugin_Continue;

    char arg[8];
    GetCmdArg(1, arg, sizeof(arg));
    int requestedTeam = StringToInt(arg);

    // Bloqueia entrada em Espectador caso já tenha escolhido um time ou partida esteja rolando
    if (requestedTeam == CS_TEAM_SPECTATOR)
    {
        if (g_iLockedTeam[client] == CS_TEAM_T || g_iLockedTeam[client] == CS_TEAM_CT)
        {
            //PrintToChat(client, " \x01\x04[Mix]\x01 Bloqueado! Você já está travado no time \x03%s\x01 e não pode ir para Espectador.", g_iLockedTeam[client] == CS_TEAM_CT ? "CT" : "TR");
            return Plugin_Handled;
        }
        if (g_bMatchStarted)
        {
            PrintToChat(client, " \x01\x04[Mix]\x01 Entrada em Espectador bloqueada durante a partida.");
            return Plugin_Handled;
        }
        return Plugin_Continue;
    }

    int ctCount = GetTeamHumanCount(CS_TEAM_CT);
    int tCount = GetTeamHumanCount(CS_TEAM_T);

    // 1. JOGADOR JÁ ESTÁ TRAVADO EM UM TIME NESTA SESSÃO (BLOQUEIO DE TROCA)
    if (g_iLockedTeam[client] == CS_TEAM_T || g_iLockedTeam[client] == CS_TEAM_CT)
    {
        int lockedTeam = g_iLockedTeam[client];

        if (requestedTeam == lockedTeam)
        {
            return Plugin_Continue;
        }

        //PrintToChat(client, " \x01\x04[Mix]\x01 Bloqueado! Você já entrou no time \x03%s\x01 e não pode entrar no outro time.", lockedTeam == CS_TEAM_CT ? "CT" : "TR");
        return Plugin_Handled;
    }

    // 2. ESCOLHA DE TIME DO JOGADOR (BALANCEAMENTO RIGOROSO + TRAVA)
    if (requestedTeam == 0) // Auto-Select
    {
        if (ctCount >= 5 && tCount >= 5)
        {
            //PrintToChat(client, " \x01\x04[Mix]\x01 Os times já estão cheios!");
            return Plugin_Handled;
        }

        int balancedTeam = (ctCount <= tCount) ? CS_TEAM_CT : CS_TEAM_T;
        LockPlayerTeam(client, balancedTeam);
        SetClientTeamSafe(client, balancedTeam);
        //PrintToChat(client, " \x01\x04[Mix]\x01 Você entrou no time \x03%s\x01. Sua equipe está travada!", balancedTeam == CS_TEAM_CT ? "CT" : "TR");
        return Plugin_Handled;
    }

    if (requestedTeam == CS_TEAM_T || requestedTeam == CS_TEAM_CT)
    {
        int reqCount = (requestedTeam == CS_TEAM_CT) ? ctCount : tCount;
        int otherCount = (requestedTeam == CS_TEAM_CT) ? tCount : ctCount;

        if (reqCount >= 5)
        {
           // PrintToChat(client, " \x01\x04[Mix]\x01 Este time já está cheio (5/5)!");
            return Plugin_Handled;
        }

        if (sm_mix_balance.BoolValue && reqCount > otherCount)
        {
            //PrintToChat(client, " \x01\x04[Mix]\x01 Balanceamento rigoroso ativo! Entre no time \x03%s\x01 para manter os times iguais.", requestedTeam == CS_TEAM_CT ? "TR" : "CT");
            return Plugin_Handled;
        }

        LockPlayerTeam(client, requestedTeam);
        //PrintToChat(client, " \x01\x04[Mix]\x01 Você entrou no time \x03%s\x01. Sua equipe está travada!", requestedTeam == CS_TEAM_CT ? "CT" : "TR");
        return Plugin_Continue;
    }

    return Plugin_Continue;
}

public Action Cmd_Ready(int client, int args) { PlayerReady(client); return Plugin_Handled; }
public Action Cmd_Unready(int client, int args) { PlayerUnready(client); return Plugin_Handled; }
public Action Cmd_Guns(int client, int args) { ShowGunsMenu(client); return Plugin_Handled; }
public Action Cmd_Pause(int client, int args) { HandlePause(client); return Plugin_Handled; }
public Action Cmd_Unpause(int client, int args) { HandleUnpause(client); return Plugin_Handled; }
public Action Cmd_Status(int client, int args) { 
    PrintToChat(client, " \x01\x04[Mix]\x01 Status: %d/%d jogadores prontos.", g_iReadyCount, GetRequiredPlayers()); 
    return Plugin_Handled; 
}
public Action Cmd_VoteKick(int client, int args) { VoteKickMenu(client); return Plugin_Handled; }
public Action Cmd_ForceReady(int client, int args) { ForceReady(client); return Plugin_Handled; }

public Action Timer_UpdateHUD(Handle timer)
{
    if (!g_bMatchStarted) ShowReadyHUD();
    return Plugin_Continue;
}

void SanitizeFileName(char[] buffer, int maxlength)
{
    for (int i = 0; i < strlen(buffer); i++)
    {
        if (buffer[i] == ' ' || buffer[i] == '/' || buffer[i] == '\\' || buffer[i] == ':' || 
            buffer[i] == '*' || buffer[i] == '?' || buffer[i] == '"' || buffer[i] == '<' || 
            buffer[i] == '>' || buffer[i] == '|')
        {
            buffer[i] = '_';
        }
    }
}

public Action Timer_Countdown(Handle timer)
{
    if (g_iCountdown > 0)
    {
        PrintToChatAllMix(" \x01\x04[Mix]\x01 Match Starting");
        PrintToChatAllMix("{green}[Mix]{default} %d...", g_iCountdown);
        g_iCountdown--;
        return Plugin_Continue;
    }

    PrintToChatAll(" \x01\x04[Mix]\x01 Match Started");
    
    if (sm_mix_overtime.BoolValue)
    {
        ServerCommand("mp_overtime_enable 1");
        ServerCommand("mp_overtime_maxrounds %d", sm_mix_ot_rounds.IntValue);
    }
    
    ServerCommand("mp_autoteambalance 0");
    ServerCommand("mp_limitteams 0");
    ServerCommand("mp_startmoney 800"); 
    ServerCommand("mp_maxmoney 16000");
    ServerCommand("mp_buytime 15"); 
    ServerCommand("mp_respawn_on_death_ct 0");
    ServerCommand("mp_respawn_on_death_t 0");
    ServerCommand("mp_friendlyfire 0"); 
    ServerCommand("mp_warmup_end");
    ServerCommand("mp_restartgame 3");
    
    if (sm_mix_record_demo.BoolValue)
    {
        EnsureGOTVReady();

        if (!g_bIsRecording)
        {
            char timeStr[32], prefix[32], mapName[64];
            FormatTime(timeStr, sizeof(timeStr), "%d-%m-%Y_%H-%M", GetTime());
            sm_mix_demo_prefix.GetString(prefix, sizeof(prefix));

            int len = strlen(prefix);
            if (len > 0 && prefix[len - 1] == '_')
            {
                prefix[len - 1] = '\0';
            }

            GetCurrentMap(mapName, sizeof(mapName));
            GetMapDisplayName(mapName, mapName, sizeof(mapName));

            Format(g_szCurrentDemoBase, sizeof(g_szCurrentDemoBase), "%s_%s_%s", prefix, timeStr, mapName);
            SanitizeFileName(g_szCurrentDemoBase, sizeof(g_szCurrentDemoBase));

            g_bIsRecording = true;
            g_iDemoPart = 1;

            if (GetGOTVBotClient() > 0)
            {
                StartServerDemoRecording();
            }
            else
            {
                CreateTimer(1.0, Timer_ResumeServerDemo, _, TIMER_FLAG_NO_MAPCHANGE);
            }

            PrintToChatAll(" \x01\x04[Mix]\x01 Match: Live ON!");
            PrintToChatAll(" \x01\x04[Mix]\x01\x03 Demo: %s.dem\x01", g_szCurrentDemoBase);
        }
    }
    return Plugin_Stop;
}

public Action Event_MatchEnd(Handle event, const char[] name, bool dontBroadcast) 
{ 
    //FinishMatch(); 
    return Plugin_Continue; 
}

// ============================================================================
// VOTE KICK
// ============================================================================
void VoteKickMenu(int client)
{
    if (!sm_mix_votekick.BoolValue) return;

    Menu menu = new Menu(Handler_VoteKickSelect);
    menu.SetTitle("Expulsar jogador:");
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i) && i != client) {
            char userIdStr[12], name[MAX_NAME_LENGTH];
            IntToString(GetClientUserId(i), userIdStr, sizeof(userIdStr));
            GetClientName(i, name, sizeof(name));
            menu.AddItem(userIdStr, name);
        }
    }
    menu.Display(client, 20);
}

public int Handler_VoteKickSelect(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select) {
        char info[12];
        menu.GetItem(param2, info, sizeof(info));
        int target = GetClientOfUserId(StringToInt(info));
        if (target && IsClientInGame(target)) StartVoteKick(target);
    }
    else if (action == MenuAction_End) delete menu;
    return 0;
}

void StartVoteKick(int target)
{
    g_iVoteTarget = target;
    g_iVotesYes = 0;
    g_iVotesTotal = 0;

    Menu vote = new Menu(Handler_VoteKickAnswer);
    vote.SetTitle("Expulsar %N?", target);
    vote.AddItem("yes", "Sim");
    vote.AddItem("no", "Não");
    vote.ExitButton = false;

    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) vote.Display(i, 20);
    }
    CreateTimer(20.0, Timer_EndVote);
}

public int Handler_VoteKickAnswer(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select) {
        g_iVotesTotal++;
        char info[32];
        menu.GetItem(param2, info, sizeof(info));
        if (StrEqual(info, "yes")) g_iVotesYes++;
    }
    return 0;
}

public Action Timer_EndVote(Handle timer)
{
    if (g_iVoteTarget == -1) return Plugin_Stop;
    int target = g_iVoteTarget;
    g_iVoteTarget = -1;

    if (g_iVotesTotal > 0) {
        float percent = (float(g_iVotesYes) / float(g_iVotesTotal)) * 100.0;
        if (percent >= 70.0) {
            PrintToChatAllMix("{green}[Mix]{default} %N expulso (%.0f%%).", target, percent);
            KickClient(target, "Expulso por votação.");
        }
    }
    return Plugin_Stop;
}

void PrintToChatAllMix(const char[] format, any ...)
{
    char buffer[256];
    VFormat(buffer, sizeof(buffer), format, 2);
    ReplaceString(buffer, sizeof(buffer), "{green}", "\x04");
    ReplaceString(buffer, sizeof(buffer), "{default}", "\x01");
    PrintToChatAll(" \x01%s", buffer);
}