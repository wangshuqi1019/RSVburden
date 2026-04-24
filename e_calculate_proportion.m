clc; clear;
rng(10000); % Maintain consistency for reproducibility

% =========================================================================
% RSV Clinical Proportion Estimation: Bayesian Inference
%
% Goal: Estimate clinical proportions (e.g., ICU-to-IP, Death-to-IP) using
% Bayesian inference (Beta distribution) to account for uncertainty in 
% hospital data. Restricted to cities that passed the Incidence QC.
% =========================================================================

%% ===================== 1. User Configuration =====================
periods = {'2023_2024', '2024_2025'};
N_MC = 10000; % Iterations for Bayesian sampling

if ~exist('results', 'dir'), mkdir('results'); end

% Data column mapping
Cols.HospName = 'Hospital_Name'; 
Cols.CityName = 'city';
Cols.Econ     = 'economy_4';
Cols.Prov     = 'province';
Cols.AgeGroup = 'Age_Group';

% Define tasks: [Name, Group, Numerator_Col, Denominator_Col]
Tasks = struct();
idx = 1;
% >>> Elder Indicators (>=65Y) <<<
Tasks(idx).Name = 'HospToOutp'; Tasks(idx).Group = 'Elder'; Tasks(idx).NumCol = 'OP_to_IP_Distinct_Patients'; Tasks(idx).DenomCol = 'OP_Distinct_Patients'; idx=idx+1;
Tasks(idx).Name = 'OxToHosp';   Tasks(idx).Group = 'Elder'; Tasks(idx).NumCol = 'IP_Oxygen_Distinct_Patients'; Tasks(idx).DenomCol = 'IP_Distinct_Patients'; idx=idx+1;
Tasks(idx).Name = 'ICUToHosp';  Tasks(idx).Group = 'Elder'; Tasks(idx).NumCol = 'IP_ICU_Distinct_Patients';    Tasks(idx).DenomCol = 'IP_Distinct_Patients'; idx=idx+1;
Tasks(idx).Name = 'DeathToHosp';Tasks(idx).Group = 'Elder'; Tasks(idx).NumCol = 'IP_Death_Distinct_Patients';  Tasks(idx).DenomCol = 'IP_Distinct_Patients'; idx=idx+1;
% >>> Child Indicators (<5Y) <<<
Tasks(idx).Name = 'HospToOutp'; Tasks(idx).Group = 'Child'; Tasks(idx).NumCol = 'OP_to_IP_Distinct_Patients'; Tasks(idx).DenomCol = 'OP_Distinct_Patients'; idx=idx+1;
Tasks(idx).Name = 'OxToHosp';   Tasks(idx).Group = 'Child'; Tasks(idx).NumCol = 'IP_Oxygen_Distinct_Patients'; Tasks(idx).DenomCol = 'IP_Distinct_Patients'; idx=idx+1;
Tasks(idx).Name = 'ICUToHosp';  Tasks(idx).Group = 'Child'; Tasks(idx).NumCol = 'IP_ICU_Distinct_Patients';    Tasks(idx).DenomCol = 'IP_Distinct_Patients'; idx=idx+1;
Tasks(idx).Name = 'DeathToHosp';Tasks(idx).Group = 'Child'; Tasks(idx).NumCol = 'IP_Death_Distinct_Patients';  Tasks(idx).DenomCol = 'IP_Distinct_Patients'; idx=idx+1;

%% ===================== 2. Annual Processing Loop =====================
for p = 1:length(periods)
    current_period = periods{p};
    input_file     = sprintf('data/c_data_input_%s.xlsx', current_period);
    ref_rate_xlsx  = sprintf('results/d_Rate_Results_%s.xlsx', current_period);
    out_excel      = sprintf('results/e_Proportion_Results_%s.xlsx', current_period);
    
    fprintf('\n%s\n', repmat('=', 1, 75));
    fprintf('>>> CALCULATING FILTERED PROPORTIONS: [%s]\n', current_period);
    
    if ~isfile(input_file) || ~isfile(ref_rate_xlsx)
        fprintf('  ! Error: Required input files for [%s] missing. Skipping.\n', current_period); continue;
    end
    
    % Load reporting confirmation whitelists
    ip_sum_file = sprintf('data/a_inpatient_summary_%s.xlsx', current_period);
    op_sum_file = sprintf('data/a_outpatient_summary_%s.xlsx', current_period);
    ox_sum_file = sprintf('data/a_oxygen_summary_%s.xlsx', current_period);
    
    reported_ip_hosp = string.empty; reported_op_hosp = string.empty; reported_ox_hosp = string.empty;
    if isfile(ip_sum_file), t_ip = readtable(ip_sum_file, 'VariableNamingRule', 'preserve'); reported_ip_hosp = unique(string(t_ip.Hospital_Name)); end
    if isfile(op_sum_file), t_op = readtable(op_sum_file, 'VariableNamingRule', 'preserve'); reported_op_hosp = unique(string(t_op.Hospital_Name)); end
    if isfile(ox_sum_file), t_ox = readtable(ox_sum_file, 'VariableNamingRule', 'preserve'); reported_ox_hosp = unique(string(t_ox.Hospital_Name)); end

    raw_data = readtable(input_file, 'VariableNamingRule', 'preserve');
    raw_data.(Cols.HospName) = string(raw_data.(Cols.HospName));
    raw_data.(Cols.CityName) = string(raw_data.(Cols.CityName));
    raw_data.(Cols.Prov)     = string(raw_data.(Cols.Prov));
    raw_data.(Cols.AgeGroup) = string(raw_data.(Cols.AgeGroup));

    AnnualOutputData = struct(); 
    Groups = unique({Tasks.Group});
    
    for g = 1:length(Groups)
        grp = Groups{g}; 
        g_idx = find(strcmp({Tasks.Group}, grp));
        
        % 2.1 Identify QC-passed cities from Step D results
        ref_sheet = sprintf('%s_Filt_City', grp);
        RefTable = readtable(ref_rate_xlsx, 'Sheet', ref_sheet, 'VariableNamingRule', 'preserve');
        filt_city_names = strtrim(string(RefTable.City));
        
        % Filter data to only include these cities
        data = raw_data(ismember(strtrim(raw_data.(Cols.CityName)), filt_city_names), :);
        [~, unique_idx] = unique(data.(Cols.CityName), 'stable');
        city_meta = data(unique_idx, {Cols.CityName, Cols.Prov, Cols.Econ});
        
        % Economic mapping for sorting
        econ_numeric = zeros(height(city_meta), 1);
        econ_str = string(city_meta.(Cols.Econ));
        econ_numeric(econ_str == "Eastern") = 1; econ_numeric(econ_str == "Central") = 2;
        econ_numeric(econ_str == "Western") = 3; econ_numeric(econ_str == "Northeastern") = 4;
        city_meta.EconLabel = econ_numeric;
        city_meta = sortrows(city_meta, {'EconLabel', Cols.Prov, Cols.CityName});
        
        sorted_filt_cities = string(city_meta.(Cols.CityName));
        num_cities = length(sorted_filt_cities);
        [~, prov_idx] = unique(city_meta.(Cols.Prov), 'stable');
        sorted_provinces = string(city_meta.(Cols.Prov)(prov_idx));
        Prov_Econ_Labels = city_meta.EconLabel(prov_idx);

        % 2.2 Construct Filtered City Table
        Filt_City = city_meta(:, {Cols.CityName, Cols.Prov, 'EconLabel'});
        Filt_City.Properties.VariableNames{1} = 'City'; Filt_City.Properties.VariableNames{2} = 'Province';
        
        target_age = ">=65"; if strcmp(grp, 'Child'), target_age = "<5"; end
        
        fprintf('    -> Processing [%s Group]: %d cities passed QC.\n', grp, num_cities);

        for k = g_idx
            task = Tasks(k);
            key = [task.Group, '_', task.Name];
            v_med = nan(num_cities, 1); v_low = nan(num_cities, 1); v_up = nan(num_cities, 1);
            v_n = zeros(num_cities, 1); v_d = zeros(num_cities, 1);
            
            for i = 1:num_cities
                city_mask = (data.(Cols.CityName) == sorted_filt_cities(i)) & (data.(Cols.AgeGroup) == target_age);
                c_data = data(city_mask, :); if isempty(c_data), continue; end
                
                h_names = string(c_data{:, Cols.HospName});
                if contains(task.Name, 'Outp') || contains(task.Name, 'HospToOutp'), mask = ismember(h_names, reported_op_hosp);
                elseif contains(task.Name, 'Ox'), mask = ismember(h_names, reported_ox_hosp);
                else, mask = ismember(h_names, reported_ip_hosp); end
                
                s_n = sum(c_data{mask, task.NumCol}, 'omitnan');
                s_d = sum(c_data{mask, task.DenomCol}, 'omitnan');
                
                [m, l, u] = bayesian_inference(s_n, s_d, N_MC);
                v_n(i) = s_n; v_d(i) = s_d; v_med(i) = m; v_low(i) = l; v_up(i) = u;
            end
            Filt_City.([key, '_ObsNum']) = v_n; Filt_City.([key, '_ObsDenom']) = v_d;
            Filt_City.([key, '_Med']) = v_med; Filt_City.([key, '_Low']) = v_low; Filt_City.([key, '_Up']) = v_up;
        end
        
        % 2.3 Aggregate to Filtered Province and Country
        Filt_Prov = table(sorted_provinces, Prov_Econ_Labels, 'VariableNames', {'Province', 'EconLabel'});
        Filt_Country = table("China", 'VariableNames', {'Country'});
        
        for k = g_idx
            key = [Tasks(k).Group, '_', Tasks(k).Name];
            [pm, pl, pu, pn, pd] = aggregate_to_prov(Filt_City, sorted_provinces, key, N_MC);
            Filt_Prov.([key, '_ObsNum']) = pn; Filt_Prov.([key, '_ObsDenom']) = pd;
            Filt_Prov.([key, '_Med']) = pm; Filt_Prov.([key, '_Low']) = pl; Filt_Prov.([key, '_Up']) = pu;
            
            cn = sum(Filt_City.([key, '_ObsNum']), 'omitnan');
            cd = sum(Filt_City.([key, '_ObsDenom']), 'omitnan');
            [cm, cl, cu] = bayesian_inference(cn, cd, N_MC);
            Filt_Country.([key, '_ObsNum']) = cn; Filt_Country.([key, '_ObsDenom']) = cd;
            Filt_Country.([key, '_Med']) = cm; Filt_Country.([key, '_Low']) = cl; Filt_Country.([key, '_Up']) = cu;
        end
        
        AnnualOutputData.(sprintf('%s_Filt_City', grp))    = add_country_col(Filt_City);
        AnnualOutputData.(sprintf('%s_Filt_Prov', grp))    = add_country_col(Filt_Prov);
        AnnualOutputData.(sprintf('%s_Filt_Country', grp)) = Filt_Country;
    end
    
    if isfile(out_excel), delete(out_excel); end
    s_names = fieldnames(AnnualOutputData);
    for s = 1:length(s_names), writetable(AnnualOutputData.(s_names{s}), out_excel, 'Sheet', s_names{s}); end
end

%% ===================== 3. Multi-year Pooled Smoothing =====================
fprintf('\n%s\n', repmat('-', 75));
fprintf('>>> Performing Multi-year Pooled Proportion Smoothing (overall_23to25)...\n');
xlsx1 = sprintf('results/e_Proportion_Results_%s.xlsx', periods{1}); 
xlsx2 = sprintf('results/e_Proportion_Results_%s.xlsx', periods{2}); 
out_xlsx = 'results/e_Proportion_Results_overall_23to25.xlsx';

if isfile(xlsx1) && isfile(xlsx2)
    sheets = sheetnames(xlsx1); PooledOutput = struct();
    for s = 1:length(sheets)
        sheet = sheets(s);
        T1 = readtable(xlsx1, 'Sheet', sheet, 'VariableNamingRule', 'preserve');
        T2 = readtable(xlsx2, 'Sheet', sheet, 'VariableNamingRule', 'preserve');
        T_stack = [T1; T2];
        
        key_col = 'Province'; m_cols = {'Province', 'EconLabel', 'Country'};
        if ismember('City', T_stack.Properties.VariableNames), key_col = 'City'; m_cols = {'City', 'Province', 'EconLabel', 'Country'}; end
        if ismember('Country', T_stack.Properties.VariableNames) && ~ismember('Province', T_stack.Properties.VariableNames), key_col = 'Country'; m_cols = {'Country'}; end
        
        obs_cols = T_stack.Properties.VariableNames(contains(T_stack.Properties.VariableNames, '_Obs'));
        T_pooled = groupsummary(T_stack, key_col, 'sum', obs_cols);
        [~, uidx] = unique(string(T_stack.(key_col)), 'stable');
        T_final = innerjoin(T_pooled, T_stack(uidx, m_cols), 'Keys', key_col);
        for v = 1:length(obs_cols), T_final.Properties.VariableNames{['sum_', obs_cols{v}]} = obs_cols{v}; end
        T_final.GroupCount = [];
        
        cur_g = 'Elder'; if contains(sheet, 'Child'), cur_g = 'Child'; end
        g_idx = find(strcmp({Tasks.Group}, cur_g));
        for k = g_idx
            key = [Tasks(k).Group, '_', Tasks(k).Name];
            v_med = nan(height(T_final), 1); v_low = nan(height(T_final), 1); v_up = nan(height(T_final), 1);
            for i = 1:height(T_final)
                [m, l, u] = bayesian_inference(T_final.([key, '_ObsNum'])(i), T_final.([key, '_ObsDenom'])(i), N_MC);
                v_med(i)=m; v_low(i)=l; v_up(i)=u; 
            end
            T_final.([key, '_Med']) = v_med; T_final.([key, '_Low']) = v_low; T_final.([key, '_Up']) = v_up;
        end
        if ismember('Country', T_final.Properties.VariableNames) && ~ismember('Province', T_final.Properties.VariableNames), PooledOutput.(sheet) = T_final; 
        else, PooledOutput.(sheet) = add_country_col(T_final); end
    end
    if isfile(out_xlsx), delete(out_xlsx); end
    p_sheets = fieldnames(PooledOutput);
    for s = 1:length(p_sheets), writetable(PooledOutput.(p_sheets{s}), out_xlsx, 'Sheet', p_sheets{s}); end
end
disp('Process Complete! Filtered Bayesian proportions exported to /results.');

%% ===================== Helper Functions =====================
function [med, low, up] = bayesian_inference(num, den, n_mc)
    if den <= 0 || num > den || isnan(num) || isnan(den), med=NaN; low=NaN; up=NaN; return; end
    samples = betarnd(1 + num, 1 + (den - num), [n_mc, 1]);
    med = median(samples); low = quantile(samples, 0.025); up = quantile(samples, 0.975);
end

function [p_med, p_low, p_up, p_num, p_den] = aggregate_to_prov(city_table, prov_list, col_prefix, n_mc)
    n_p = length(prov_list); p_med = nan(n_p, 1); p_low = nan(n_p, 1); p_up = nan(n_p, 1); p_num = zeros(n_p, 1); p_den = zeros(n_p, 1);
    for i = 1:n_p
        rows = (string(city_table.Province) == string(prov_list(i)));
        s_n = sum(city_table.([col_prefix, '_ObsNum'])(rows), 'omitnan');
        s_d = sum(city_table.([col_prefix, '_ObsDenom'])(rows), 'omitnan');
        p_num(i) = s_n; p_den(i) = s_d;
        [med, low, up] = bayesian_inference(s_n, s_d, n_mc);
        p_med(i) = med; p_low(i) = low; p_up(i) = up;
    end
end

function T = add_country_col(T)
    if ~any(strcmp(T.Properties.VariableNames, 'Country')), T = [table(repmat("China", height(T), 1), 'VariableNames', {'Country'}), T];
    else, T = movevars(T, 'Country', 'Before', 1); end
end
