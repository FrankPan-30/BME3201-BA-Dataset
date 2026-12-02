classdef FixturePanel < handle
    % Compact desk/body test pages. Both use the same serial acquisition.
    properties (Access=private)
        App
        Engine
        Kind='fixture'
        State
        Notice=''
        Message
        Setup
        Values
        ConnectButton
        ReferenceButton
        SaveButton
        Plot
        Lines
        Axes=[1 1 1]
        Side='Left'
        MountingConfirmed=false
        MountingFigure=[]
    end
    methods
        function view=FixturePanel(parent,app,engine,kind)
            if nargin>=4,view.Kind=kind;end
            view.App=app;view.Engine=engine;bg=[.96 .97 .98];ink=[.13 .18 .25];
            isBody=strcmp(view.Kind,'body');
            if isBody,view.Axes=[5 2 2];end % previous mounting; must be confirmed again
            root=uigridlayout(parent,[6 1]);root.Padding=[24 18 24 18];root.RowSpacing=12;
            root.RowHeight={34,40,88,46,'1x',42};root.BackgroundColor=bg;
            header=uigridlayout(root,[1 2]);header.Padding=[0 0 0 0];header.ColumnWidth={'1x',390};header.BackgroundColor=bg;
            title='Desk test';if isBody,title='Body test';end
            uilabel(header,'Text',title,'FontSize',22,'FontWeight','bold','FontColor',ink);
            view.State=uilabel(header,'Text','Connecting...','HorizontalAlignment','right','FontSize',12);
            view.Setup=uilabel(root,'Text','','FontSize',12,'WordWrap','on');
            cards=uigridlayout(root,[1 3]);cards.Padding=[0 0 0 0];cards.ColumnWidth={'1x','1x','1x'};cards.BackgroundColor=bg;
            titles={'Elbow / deg','Arm elevation / deg','Lateral plane / deg'};
            view.Values=gobjects(1,3);
            for k=1:3
                p=uipanel(cards,'BackgroundColor',[1 1 1]);g=uigridlayout(p,[2 1]);g.Padding=[12 5 12 5];g.RowHeight={22,'1x'};
                uilabel(g,'Text',titles{k},'FontSize',12,'FontColor',[.4 .45 .5]);
                view.Values(k)=uilabel(g,'Text','--','FontSize',28,'FontWeight','bold','FontColor',ink);
            end
            buttons=uigridlayout(root,[1 4+isBody]);buttons.Padding=[0 0 0 0];buttons.BackgroundColor=bg;
            buttons.ColumnWidth={120,160,140,'1x'};
            if isBody,buttons.ColumnWidth={120,160,120,140,'1x'};end
            view.ConnectButton=uibutton(buttons,'Text','Connect','ButtonPushedFcn',@(~,~)view.connect());
            view.ReferenceButton=uibutton(buttons,'Text','Set reference','ButtonPushedFcn',@(~,~)view.reference());
            if isBody,uibutton(buttons,'Text','Mounting...','ButtonPushedFcn',@(~,~)view.mounting());end
            view.SaveButton=uibutton(buttons,'Text','Save results','ButtonPushedFcn',@(~,~)view.save());
            view.Message=uilabel(buttons,'Text','Set up the sensors, then set reference.','WordWrap','on','FontSize',11);
            view.Plot=uiaxes(root,'FontSize',11);hold(view.Plot,'on');grid(view.Plot,'on');
            colors=[.15 .46 .76;.91 .45 .2;.49 .39 .69];view.Lines=gobjects(1,3);
            for k=1:3,view.Lines(k)=plot(view.Plot,nan,nan,'Color',colors(k,:),'LineWidth',1.4);end
            legend(view.Plot,{'Elbow','Arm elevation','Lateral plane'},'Location','northwest','Orientation','horizontal');
            xlabel(view.Plot,'Device time / s');ylabel(view.Plot,'Angle / deg');view.Plot.Toolbar.Visible='off';
            help='Desk simulation. Fix IMU 1 & 2. Slowly lift IMU 3 +X toward the ceiling: elbow 0 -> 90 -> 0. Reference lasts 60 s.';
            if isBody
                help='Engineering IMU test. Confirm mounting; sit upright, support the straight arm forward at shoulder height. Breathe normally. Reference lasts 60 s.';
            end
            uilabel(root,'Text',help,'FontSize',11,'WordWrap','on');
            view.refresh();
        end
        function refresh(view)
            a=view.App.getStatus();s=a.Metrics;isBody=strcmp(view.Kind,'body');active=strcmp(a.TestKind,view.Kind);
            view.State.Text=sprintf('IMU %d/3 live  |  Gyro %d/3  |  Accel %d/3',sum(a.SensorLive),sum(s.gyro_calibrated),sum(s.accelerometer_calibrated));
            if isBody
                labels={'+X','-X','+Y','-Y','+Z','-Z'};confirmed='Unconfirmed';if view.MountingConfirmed,confirmed='Confirmed';end
                view.Setup.Text=sprintf('%s | %s arm | IMU 1: Sternum (%s forward) | IMU 2: Upper arm (%s distal) | IMU 3: Forearm (%s distal)', ...
                    confirmed,view.Side,labels{view.Axes(1)},labels{view.Axes(2)},labels{view.Axes(3)});
            else
                view.Setup.Text='Reference: all three boards flat, LED side up, +X arrows aligned. Expected elbow ~0, arm elevation ~90, lateral plane ~0 deg.';
            end
            if a.Connected,view.ConnectButton.Text='Disconnect';else,view.ConnectButton.Text='Connect';end
            ready=active&&a.Connected&&all(a.SensorLive)&&all(s.gyro_calibrated)&&all(s.accelerometer_calibrated);
            if isBody,ready=ready&&view.MountingConfirmed;end
            view.ReferenceButton.Enable='off';if ready&&~s.calibration_pending,view.ReferenceButton.Enable='on';end
            view.SaveButton.Enable='off';if active&&a.TestIMUFrames>0,view.SaveButton.Enable='on';end
            values=s.fixture_angles_deg;columns=22:24;
            if isBody,values=[s.elbow_deg s.elevation_deg s.lateral_plane_deg];columns=14:16;end
            if ~active||~all(a.SensorLive),values(:)=NaN;end
            for k=1:3
                text='--';if isfinite(values(k)),text=sprintf('%.1f',values(k));end
                view.Values(k).Text=text;
            end
            if ~active
                text='Select this test page to start a separate session.';
            elseif ~a.Connected
                text='Disconnected. Restore the connection and set a new reference.';
            elseif ~all(a.SensorLive)
                text='Waiting for all three IMUs. Check Live signals.';
            elseif s.calibration_pending
                text=s.calibration_message;
            elseif strcmp(s.reference_kind,view.Kind)
                text=s.pose_state;
            elseif isfield(s.calibration_diagnostics,'status')&&strcmp(s.calibration_diagnostics.status,'rejected')
                text=s.calibration_message;
            elseif ~isempty(view.Notice)
                text=view.Notice;
            elseif isBody&&~view.MountingConfirmed
                text='Open Mounting to confirm the roles, side and axes.';
            elseif ~ready
                text='Calibration incomplete. Open Live signals > Calibration.';
            elseif ~isempty(s.reference_issue)
                text=s.pose_state;
            else
                text='Ready. Set reference, then hold the reference pose for 2 s.';
            end
            if ~isempty(view.Notice)&&startsWith(view.Notice,'Saved:')&&active&&all(a.SensorLive)&&~s.calibration_pending
                text=view.Notice;
            end
            view.Message.Text=text;view.Message.Tooltip=text;
            p=view.Engine.recentPose(20);
            if ~active,p=zeros(0,24);else,p=p(p(:,1)>=a.TestStartDeviceTime,:);end
            if isempty(p)
                for k=1:3,set(view.Lines(k),'XData',nan,'YData',nan);end
            else
                for k=1:3,set(view.Lines(k),'XData',p(:,1),'YData',p(:,columns(k)));end
                right=max(20,p(end,1));xlim(view.Plot,[right-20 right]);
            end
        end
        function setMounting(view,axes,side)
            if numel(axes)~=3||any(~ismember(axes,1:6))||~ismember(side,{'Left','Right'}),error('Invalid mounting');end
            view.Axes=axes;view.Side=side;view.MountingConfirmed=false;
            if strcmp(view.activeKind(),'body'),view.Engine.cancelPoseReference('Mounting changed; confirm mounting and set reference');end
        end
        function s=getMounting(view)
            s=struct('roles',{{'Sternum','Upper arm','Forearm'}},'axes',view.Axes,'side',view.Side,'confirmed',view.MountingConfirmed);
        end
    end
    methods (Access=private)
        function kind=activeKind(view)
            s=view.App.getStatus();kind=s.TestKind;
        end
        function connect(view)
            view.Notice='';view.App.connect();view.refresh();
        end
        function reference(view)
            view.Notice='';
            [ok,message]=view.Engine.beginCalibration([view.Kind '_reference'],view.Axes,view.Side);
            if ~ok,view.Notice=message;end
            view.refresh();
        end
        function save(view)
            view.Notice='Saving IMU results...';view.refresh();drawnow;
            try
                % The requested kind must match the active test context.
                folder=view.App.exportIMUDataForTest(view.Kind);[~,name]=fileparts(folder);
                view.Notice=['Saved: ' name];
            catch err
                view.Notice=['Save failed: ' err.message];
            end
            view.refresh();
        end
        function mounting(view)
            if ~isempty(view.MountingFigure)&&isgraphics(view.MountingFigure),figure(view.MountingFigure);return;end
            f=uifigure('Name','Body mounting','Position',[250 170 680 440],'WindowStyle','modal');view.MountingFigure=f;
            g=uigridlayout(f,[7 2]);g.ColumnWidth={200,'1x'};g.RowHeight={64,32,32,32,32,44,36};g.Padding=[22 18 22 18];
            intro=uilabel(g,'Text','Confirm which physical board is on each segment. Axis means the direction pointing FORWARD in the straight-arm reference pose.','WordWrap','on');intro.Layout.Column=[1 2];
            uilabel(g,'Text','Tested arm');side=uidropdown(g,'Items',{'Left','Right'},'Value',view.Side);
            axes=gobjects(1,3);roles={'IMU 1 / Sternum','IMU 2 / Upper arm','IMU 3 / Forearm'};
            for k=1:3
                uilabel(g,'Text',roles{k});axes(k)=uidropdown(g,'Items',{'+X','-X','+Y','-Y','+Z','-Z'},'ItemsData',1:6,'Value',view.Axes(k));
            end
            confirm=uicheckbox(g,'Text','I checked the roles and axes on the actual mounting.','Value',false);confirm.Layout.Column=[1 2];
            uibutton(g,'Text','Cancel','ButtonPushedFcn',@(~,~)delete(f));
            apply=uibutton(g,'Text','Apply mounting','Enable','off','ButtonPushedFcn',@(~,~)view.applyMounting(f,axes,side));
            confirm.ValueChangedFcn=@(s,~)set(apply,'Enable',matlab.lang.OnOffSwitchState(s.Value));
        end
        function applyMounting(view,f,axes,side)
            view.Axes=arrayfun(@(x)x.Value,axes);view.Side=side.Value;view.MountingConfirmed=true;view.Notice='';
            s=view.App.getStatus();if strcmp(s.TestKind,'body'),view.Engine.cancelPoseReference('Mounting confirmed; set body reference');end
            delete(f);view.refresh();
        end
    end
end
